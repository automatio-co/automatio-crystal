require "spec"
require "../src/automatio"
require "./stand_in"

enum Kind
  Rock
  GasGiant
end

struct Planet
  include JSON::Serializable

  getter name : String
  @[Automatio::Column("confirmed moons")]
  getter moons : Int32
  @[JSON::Field(key: "periodDays")]
  getter period : Float64?
  getter kind : Kind
  getter? ring : Bool?
  getter names : Array(String)?
  @[JSON::Field(ignore: true)]
  getter note : String = "mine"
end

record Event, title : String, at : Time do
  include JSON::Serializable
end

def with_stand_in(**options, &)
  server = StandIn.new
  client = Automatio::Client.new("test-key", **options, url: server.url)
  client.pause = 1.millisecond
  yield server, client
ensure
  server.try &.close
end

def rows(*list)
  %({"rows": [#{list.join(", ")}], "sources": ["https://example.org/a"]})
end

EARTH = %({"name": "Earth", "moons": 1, "periodDays": 365.256, "kind": "rock", "ring": false, "names": ["Terra"]})

describe Automatio::Client do
  it "asks and returns the text with its sources" do
    with_stand_in(max_credits: 50) do |server, client|
      server.answers << %(Here it is:\n```json\n{"answer": " In 2014. ", "sources": ["https://crystal-lang.org/", "no address", 3, "https://crystal-lang.org/"]}\n```)
      answer = client.ask("When was Crystal released?")
      answer.to_s.should eq "In 2014."
      answer.sources.should eq ["https://crystal-lang.org/"]
      answer.credits.should eq 21
      client.spent.should eq 21
      server.asked[0]["goal"].as_s.should start_with "When was Crystal released?\n"
      server.asked[0]["idempotencyKey"].as_s.should start_with "crystal-"
      server.keys.uniq.should eq ["Bearer test-key"]
      server.calls.should eq ["POST /api/v1/agent", "GET /api/v1/agent/job-1", "GET /api/v1/agent/job-1"]
    end
  end

  it "turns the fields of a type into columns" do
    with_stand_in do |server, client|
      server.answers << rows(EARTH)
      client.rows(Planet, "Planets", limit: 9)
      goal = server.asked[0]["goal"].as_s
      goal.should contain <<-COLUMNS
        - "name": text
        - "moons": whole number, written without a decimal point (confirmed moons)
        - "periodDays": number, or null
        - "kind": one of "rock", "gas_giant"
        - "ring": true or false, or null
        - "names": list of texts, or null

        COLUMNS
      goal.should contain "At most 9 rows"
      goal.should_not contain "note"
    end
  end

  it "returns rows of the type and keeps the ones with gaps apart" do
    with_stand_in do |server, client|
      server.answers << rows(EARTH,
        %({"name": "Saturn", "moons": 274, "periodDays": null, "kind": "gas_giant"}),
        %({"name": "Vulcan", "moons": null, "kind": "rock"}),
        %({"name": "Nibiru", "moons": 1, "kind": "ice"}),
        %("text"))
      table = client.rows(Planet, "Planets")
      table.map(&.name).should eq ["Earth", "Saturn"]
      table.first.period.should eq 365.256
      table.rows[1].kind.gas_giant?.should be_true
      table.rows[1].period.should be_nil
      table.incomplete.size.should eq 3
      table.incomplete[0]["name"].should eq "Vulcan"
      table.sources.should eq ["https://example.org/a"]
    end
  end

  it "reads times" do
    with_stand_in do |server, client|
      server.answers << rows(%({"title": "Landing", "at": "1969-07-20T20:17:00Z"}), %({"title": "Later", "at": "soon"}))
      table = client.rows(Event, "Events")
      table.first.at.should eq Time.utc(1969, 7, 20, 20, 17)
      table.incomplete.size.should eq 1
    end
  end

  it "says so when the answer has another form" do
    with_stand_in do |server, client|
      server.answers = ["I do not know.", %({"rows": "none"}), %({"answer": ""}), "}{"]
      expect_raises(Automatio::FailedError, "form") { client.ask("?") }
      expect_raises(Automatio::FailedError, "form") { client.rows(Event, "?") }
      expect_raises(Automatio::FailedError, "form") { client.ask("?") }
      expect_raises(Automatio::FailedError, "form") { client.ask("?") }
      client.spent.should eq 84
    end
  end

  it "says so when the task fails or waits for a person, and counts what it cost" do
    with_stand_in do |server, client|
      server.final = "failed"
      error = expect_raises(Automatio::FailedError, "failed") { client.ask("?") }
      error.task.id.should eq "job-1"
      server.final = "awaiting_input"
      expect_raises(Automatio::FailedError, "asks something back") { client.ask("?") }
      client.spent.should eq 42
    end
  end

  it "stops waiting, the task stays findable" do
    with_stand_in(timeout: 30.milliseconds) do |server, client|
      server.polls = 1_000_000
      error = expect_raises(Automatio::TimeoutError, "goes on") { client.ask("?") }
      client.task(error.task.id).running?.should be_true
      server.finish
      server.answers << %({"answer": "late"})
      client.ask(error.task).text.should eq "late"
      server.calls.count("POST /api/v1/agent").should eq 1
    end
  end

  it "starts nothing new over the limit" do
    with_stand_in(max_credits: 20) do |server, client|
      server.answers << %({"answer": "one"})
      client.ask("?")
      expect_raises(Automatio::LimitError, "21.0 credits") { client.ask("?") }
      expect_raises(Automatio::LimitError) { client.search("?") }
      server.asked.size.should eq 1
    end
  end

  it "tries again with the same key for the task, and only then" do
    with_stand_in do |server, client|
      server.codes.concat([{503, "", nil}, {429, "{}", nil}])
      server.answers << %({"answer": "one"})
      client.ask("?").text.should eq "one"
      server.calls.count("POST /api/v1/agent").should eq 3
      server.codes.concat([{503, "", nil}])
      expect_raises(Automatio::RefusedError, "503") { client.search("crystal") }
      server.calls.count("POST /api/v1/tools/web_search").should eq 1
    end
  end

  it "passes on why a call was refused" do
    with_stand_in do |server, client|
      server.codes.concat([{401, "", nil}, {402, %({"error":"No credits left"}), nil}, {403, %({"error":"Agent runs are off for this key"}), nil}, {404, "<html>", nil}])
      expect_raises(Automatio::RefusedError, "does not know this API key") { client.ask("?") }.status.should eq 401
      expect_raises(Automatio::RefusedError, "No credits left") { client.ask("?") }
      expect_raises(Automatio::RefusedError, "Agent runs are off") { client.ask("?") }
      expect_raises(Automatio::RefusedError, "status 404") { client.ask("?") }
    end
  end

  it "does not follow a redirect with the key" do
    with_stand_in do |server, client|
      server.codes.concat([{302, "", nil}])
      expect_raises(Automatio::RefusedError, "302") { client.ask("?") }
      server.calls.size.should eq 1
    end
  end

  it "asks many questions at once" do
    with_stand_in do |server, client|
      server.answers = Array.new(20) { |i| %({"answer": "#{i}"}) }
      channel = Channel(String).new
      20.times { |i| spawn { channel.send client.ask("Question #{i}").text } }
      Array.new(20) { channel.receive }.map(&.to_i).sort.should eq (0...20).to_a
      client.spent.should eq 420
    end
  end

  it "searches and reads" do
    with_stand_in do |server, client|
      hit = client.search("crystal", country: "us").first
      hit.url.should eq "https://crystal-lang.org"
      hit.description.should be_nil
      server.asked[0].should eq({"query" => "crystal", "country" => "us"})
      client.read("https://example.com").should eq "# Title"
      client.spent.should eq 2
    end
  end

  it "needs a key that can be one, and https" do
    previous = ENV.delete("AUTOMATIO_API_KEY")
    expect_raises(Automatio::Error, "No API key") { Automatio::Client.new }
    expect_raises(Automatio::Error, "do not belong") { Automatio::Client.new("a\r\nX: b") }
    expect_raises(Automatio::Error, "https only") { Automatio::Client.new("a", url: "http://example.com") }
    ENV["AUTOMATIO_API_KEY"] = " from-env\n"
    Automatio::Client.new.timeout.should eq 5.minutes
  ensure
    ENV["AUTOMATIO_API_KEY"] = previous
  end

  it "says that automatio.ai cannot be reached" do
    client = Automatio::Client.new("a", url: "http://127.0.0.1:9")
    client.pause = 1.millisecond
    expect_raises(Automatio::ConnectionError, "could not be reached") { client.read("https://example.com") }
  end
end
