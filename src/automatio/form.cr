require "json"

module Automatio
  # Says more about a field of a row than its name does.
  #
  # ```
  # @[Automatio::Column("in kilometres, from the sun on average")]
  # getter distance : Float64?
  # ```
  annotation Column
  end

  # :nodoc:
  # The columns of a row type, written for the language model. They are worked out while your program is compiled.
  module Form
    def self.columns(type : T.class) : String forall T
      {% begin %}
        {% raise "Automatio: #{T} needs `include JSON::Serializable`" unless T < ::JSON::Serializable %}
        String.build do |io|
          {% for var in T.instance_vars %}
            {% field = var.annotation(::JSON::Field) %}
            {% unless field && (field[:ignore] || field[:ignore_deserialize]) %}
              {% key = (field && field[:key]) || var.name.stringify %}
              {% hint = var.annotation(::Automatio::Column) %}
              {% kinds = var.type.union_types.reject { |kind| kind == ::Nil } %}
              {% raise "Automatio: #{T}##{var.name} can have several types, a column needs one" if kinds.size != 1 %}
              io << "- " << {{ key }}.to_json << ": "
              {% kind = kinds.first %}
              {% if kind == ::String %}
                io << "text"
              {% elsif kind <= ::Int %}
                io << "whole number, written without a decimal point"
              {% elsif kind <= ::Float %}
                io << "number"
              {% elsif kind == ::Bool %}
                io << "true or false"
              {% elsif kind == ::Time %}
                io << "date and time as in 2027-01-31T00:00:00Z"
              {% elsif kind < ::Enum %}
                io << "one of " << {{ kind }}.names.map(&.underscore.to_json).join(", ")
              {% elsif kind == ::Array(::String) %}
                io << "list of texts"
              {% else %}
                {% raise "Automatio: #{T}##{var.name} is #{kind}. A column can be String, a whole or decimal number, Bool, Time, an enum or Array(String)" %}
              {% end %}
              {% if hint %}
                io << " (" << {{ hint[0] }} << ')'
              {% end %}
              {% if var.type.nilable? %}
                io << ", or null"
              {% end %}
              io << '\n'
            {% end %}
          {% end %}
        end
      {% end %}
    end

    # The JSON object in a text, also when words or a code fence stand around it.
    def self.object(text : String) : Hash(String, JSON::Any)?
      first, last = text.index('{'), text.rindex('}')
      return unless first && last && first < last
      JSON.parse(text[first..last]).as_h?
    rescue JSON::ParseException
      nil
    end

    def self.sources(data : Hash(String, JSON::Any)) : Array(String)
      list = data["sources"]?.try(&.as_a?) || [] of JSON::Any
      list.compact_map(&.as_s?).select(&.matches?(/\Ahttps?:\/\/\S+\z/)).uniq!
    end
  end
end
