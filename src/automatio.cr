# Client for [Automatio](https://automatio.ai). You ask a question in plain words, a language model at automatio.ai
# looks for the answer on the web and your program gets text, or rows of a type that you declared, with the addresses
# of the pages behind them.
#
# ```
# require "automatio"
#
# automatio = Automatio::Client.new # reads AUTOMATIO_API_KEY
# answer = automatio.ask("When was the first version of Crystal released?")
# answer.text    # => "..."
# answer.sources # => ["https://..."]
# ```
module Automatio
  VERSION = "1.0.0"
end

require "./automatio/error"
require "./automatio/types"
require "./automatio/form"
require "./automatio/client"
