require "http/client"
require "log"
require "uuid"

module Automatio
  Log = ::Log.for("automatio")

  # Talks to automatio.ai with one API key. One client may be used by many fibers at the same time.
  class Client
    # :nodoc:
    KEYS = "https://automatio.ai/integrations?tab=api-keys"

    # How long `#ask` and `#rows` wait for an answer.
    property timeout : Time::Span

    # No new call is started once `#spent` has reached this number. A call that runs can go over it.
    property max_credits : Float64?

    # :nodoc:
    property pause : Time::Span = 4.seconds

    @key : String
    @spent = 0.0
    @lock = Mutex.new

    # Takes the key from *key* or from the environment variable `AUTOMATIO_API_KEY`. Make one at
    # [automatio.ai](https://automatio.ai/integrations?tab=api-keys) and switch on "Agent runs" for it.
    def initialize(key : String? = nil, *, @timeout = 5.minutes, max_credits : Number? = nil, url : String = "https://automatio.ai")
      @key = (key || ENV["AUTOMATIO_API_KEY"]? || "").strip
      raise Error.new("No API key. Make one at #{KEYS} and put it in AUTOMATIO_API_KEY") if @key.empty?
      raise Error.new("The API key has characters that do not belong there") unless @key.matches?(/\A[\x21-\x7e]+\z/)
      @max_credits = max_credits.try(&.to_f)
      @server = URI.parse(url)
      unless @server.scheme == "https" || @server.host.in?("127.0.0.1", "localhost")
        raise Error.new("The key is sent over https only")
      end
    end

    # Credits this client has used for finished tasks and for `#search` and `#read`.
    def spent : Float64
      @lock.synchronize { @spent }
    end

    # Asks a question and waits for the answer.
    def ask(question : String) : Answer
      ask(start(<<-GOAL))
        #{question}

        Answer with one JSON object and nothing else: {"answer": "...", "sources": [...]}. The answer is plain text in the
        language of the question, without addresses in it. sources: the addresses of the pages you took it from.
        GOAL
    end

    # Waits once more for a question that `#ask` stopped waiting for.
    #
    # ```
    # begin
    #   answer = automatio.ask("...")
    # rescue late : Automatio::TimeoutError
    #   answer = automatio.ask(late.task)
    # end
    # ```
    def ask(task : Task) : Answer
      task = wait(task)
      data = task.result.try { |text| Form.object(text) }
      text = data.try(&.["answer"]?).try(&.as_s?).try(&.strip)
      raise FailedError.new("The answer has not the form that was asked for", task) if data.nil? || text.nil? || text.empty?
      Answer.new(text, Form.sources(data), task)
    end

    # Asks for a list and waits for it. *type* needs `include JSON::Serializable`; its fields become the columns.
    #
    # ```
    # record Planet, name : String, moons : Int32, days : Float64? do
    #   include JSON::Serializable
    # end
    #
    # table = automatio.rows(Planet, "The planets of the solar system: known moons, orbital period in days")
    # table.max_by(&.moons).name # => "Saturn"
    # ```
    def rows(type : T.class, question : String, *, limit : Int32 = 100) : Table(T) forall T
      rows(T, start(<<-GOAL))
        #{question}

        Answer with one JSON object and nothing else: {"rows": [...], "sources": [...]}. Each row is an object with these keys:
        #{Form.columns(T)}
        Write null for a value you did not find, never a guess. At most #{limit} rows.
        sources: the addresses of the pages with these facts.
        GOAL
    end

    # Waits once more for a list that `#rows` stopped waiting for.
    def rows(type : T.class, task : Task) : Table(T) forall T
      task = wait(task)
      data = task.result.try { |text| Form.object(text) }
      list = data.try(&.["rows"]?).try(&.as_a?)
      raise FailedError.new("The answer has not the form that was asked for", task) if data.nil? || list.nil?
      rows, incomplete = [] of T, [] of JSON::Any
      list.each do |row|
        rows << T.from_json(row.to_json)
      rescue JSON::ParseException | ArgumentError | Time::Format::Error
        incomplete << row
      end
      Log.warn { "#{incomplete.size} of #{list.size} rows do not fit #{T}" } unless incomplete.empty?
      Table(T).new(rows, incomplete, Form.sources(data), task)
    end

    # Starts a task and does not wait. The same *idempotency_key* never starts a second one.
    def start(goal : String, *, idempotency_key : String = "crystal-#{UUID.random}") : Task
      guard
      Task.from_json(call("POST", "/agent", {goal: goal, idempotencyKey: idempotency_key}.to_json))
    end

    # The present state of a task.
    def task(id : String) : Task
      Task.from_json(call("GET", "/agent/#{URI.encode_path_segment(id)}"))
    end

    # Waits until *task* is completed.
    def wait(task : Task, timeout : Time::Span = @timeout) : Task
      ends = now + timeout
      while task.running?
        raise TimeoutError.new("No answer after #{timeout.total_seconds.to_i} seconds, task #{task.id} goes on", task) if now >= ends
        sleep pause
        task = task(task.id)
      end
      add(task.credits)
      return task if task.status == "completed" && task.result.try(&.presence)
      raise FailedError.new("The task asks something back, answer it at automatio.ai", task) if task.status == "awaiting_input"
      raise FailedError.new("The task ended without an answer (#{task.status})", task)
    end

    # Searches the web. Costs one credit.
    def search(words : String, *, country : String? = nil, language : String? = nil) : Array(Hit)
      body = {"query" => words, "country" => country, "language" => language}.compact
      Array(Hit).from_json(tool("web_search", body)["results"].to_json)
    end

    # Reads a public web page as Markdown. Costs one credit.
    def read(url : String) : String
      tool("web_read_url", {"url" => url})["content"].as_s
    end

    private def now
      {% if compare_versions(Crystal::VERSION, "1.19.0") >= 0 %}
        Time.instant
      {% else %}
        Time.monotonic
      {% end %}
    end

    private def tool(name, body) : JSON::Any
      guard
      answer = JSON.parse(call("POST", "/tools/#{name}", body.to_json, repeat: false))
      add(answer["creditsUsed"]?.try { |credits| credits.as_f? || credits.as_i?.try(&.to_f) } || 1.0)
      data = answer["data"]?
      if answer["success"]?.try(&.as_bool?) == false || data.nil? || data.raw.nil?
        raise RefusedError.new(answer["error"]?.try(&.as_s?) || "automatio.ai sent no data", 200)
      end
      data
    rescue error : KeyError | TypeCastError
      raise ConnectionError.new("The answer of automatio.ai was not readable", error)
    end

    private def guard : Nil
      limit = max_credits
      raise LimitError.new("#{spent} credits are used, the limit is #{limit}") if limit && spent >= limit
    end

    private def add(credits : Float64) : Nil
      @lock.synchronize { @spent += credits }
    end

    # Only a call that is free or that carries an idempotency key is repeated after a failure of the server.
    private def call(method : String, path : String, body : String? = nil, *, repeat : Bool = true) : String
      try = 1
      loop do
        wait = nil
        begin
          response = request(method, path, body)
          return response.body if response.success?
          problem = refusal(response)
          again = response.status_code == 429 || (repeat && response.status_code >= 500)
          wait = response.headers["Retry-After"]?.try(&.to_i?).try(&.clamp(1, 60).seconds)
        rescue error : IO::Error | Socket::Error | OpenSSL::Error
          problem = ConnectionError.new("automatio.ai could not be reached", error)
          again = repeat
        end
        raise problem if !again || try == 5
        Log.info { "#{problem.message}, try #{try + 1}" }
        sleep(wait || pause * try / 2)
        try += 1
      end
    end

    private def request(method, path, body) : HTTP::Client::Response
      HTTP::Client.new(@server) do |http|
        http.connect_timeout = 15.seconds
        http.read_timeout = 200.seconds
        headers = HTTP::Headers{"Authorization" => "Bearer #{@key}", "Accept" => "application/json", "User-Agent" => "automatio-crystal/#{VERSION}"}
        headers["Content-Type"] = "application/json" if body
        return http.exec(method, "/api/v1#{path}", headers, body)
      end
    end

    private def refusal(response) : RefusedError
      status = response.status_code
      said = JSON.parse(response.body)["error"]?.try(&.as_s?) rescue nil
      text = case status
             when 401 then "automatio.ai does not know this API key. Make one at #{KEYS}"
             when 402 then said || "The Automatio account has no credits left"
             else          said || "automatio.ai answered with status #{status}"
             end
      RefusedError.new(text, status)
    end
  end
end
