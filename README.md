# automatio

Ask the web from [Crystal](https://crystal-lang.org) and get typed answers with their sources.

You declare a type and ask a question in plain words. A language model at [Automatio](https://automatio.ai) looks for the answer on the web, and your program gets an array of that type. The columns are worked out from the fields of the type while your program is compiled.

```crystal
require "automatio"

struct Planet
  include JSON::Serializable

  getter name : String
  @[Automatio::Column("confirmed moons")]
  getter moons : Int32
  @[Automatio::Column("mean distance from the sun in astronomical units")]
  getter distance : Float64
  @[Automatio::Column("orbital period in years")]
  getter years : Float64
end

automatio = Automatio::Client.new
table = automatio.rows(Planet, "All eight planets of the solar system")

table.each do |planet|
  puts "#{planet.name}: #{planet.years ** 2 / planet.distance ** 3}"
end
puts table.sources
```

[examples/planets.cr](examples/planets.cr) with its real answer of 1 January 2027, 108 credits. The last column is Kepler's third law:

```
Planet      Moons   Distance      Years   Years² / distance³
Mercury         0      0.387      0.241                1.002
Venus           0      0.723      0.615                1.001
Earth           1      1.000      1.000                1.000
Mars            2      1.524      1.881                1.000
Jupiter       115      5.204     11.860                0.998
Saturn        293      9.570     29.450                0.990
Uranus         28     19.190     84.010                0.999
Neptune        16     30.070    164.790                0.999
```

## Install

```yaml
dependencies:
  automatio:
    github: automatio-co/automatio-crystal
```

Then make an API key at [automatio.ai](https://automatio.ai/integrations?tab=api-keys), switch on **Agent runs** for it, and put it in the environment variable `AUTOMATIO_API_KEY`. An account is free to start with 1,000 credits, no card; paid plans start at $18 a month. **Max credits per job** on the key limits what one question can spend.

Crystal 1.10 or newer. No other shards are needed.

## Use

**A question in words**

```crystal
answer = automatio.ask("Which Crystal release brought Windows support out of preview?")
answer.text
answer.sources # addresses of pages
answer.credits
```

**Rows.** A field can be `String`, a whole or decimal number, `Bool`, `Time`, an enum or `Array(String)`. Anything else is a compile error. `@[JSON::Field(key: "...")]` and `ignore: true` work as usual.

```crystal
enum Status
  Active
  Archived
end

record Project, name : String, status : Status, since : Time?, license : String? do
  include JSON::Serializable
end

table = automatio.rows(Project, "HTTP routers written in Crystal", limit: 20)
table.rows       # Array(Project)
table.incomplete # Array(JSON::Any)
```

The model writes null for what it did not find. A row without a value for a field that is not nilable goes to `incomplete`, so a gap is seen and never filled with a guess. Write `String?` to accept it.

**Many questions at once.** One client can be used by many fibers.

```crystal
channel = Channel(Automatio::Answer).new
questions.each { |question| spawn { channel.send automatio.ask(question) } }
questions.each { puts channel.receive }
```

Rescue `Automatio::Error` inside the fiber, otherwise the channel waits for an answer that never comes.

**A question that takes long.** A list can take some minutes. When `timeout` (five minutes) is over, the task goes on at Automatio and nothing is paid twice:

```crystal
begin
  table = automatio.rows(Planet, "...")
rescue late : Automatio::TimeoutError
  table = automatio.rows(Planet, late.task) # waits for the same task
end
```

**A limit for the program.** `Automatio::Client.new(max_credits: 200)` starts nothing new once 200 credits are used.

**The web without an agent.** `automatio.search("crystal shards")` returns results, `automatio.read("https://example.com")` a page as Markdown. One credit each.

Everything that can go wrong is an `Automatio::Error`: `RefusedError` (an unknown key, no credits left), `FailedError`, `TimeoutError`, `LimitError`, `ConnectionError`. The [API documentation](https://automatio-co.github.io/automatio-crystal/) has the details.

## Good to know

- Answers are written by a language model and can be wrong, sources too. Check what matters.
- Your questions and your key go to automatio.ai and nowhere else. Keep the key out of your source code.
- This shard was written with the help of an AI coding tool (Claude Code). Its specs run on Linux, macOS and Windows against a stand-in server.

## Help

[Open an issue](https://github.com/automatio-co/automatio-crystal/issues) or write to support@automatio.ai. MIT license.
