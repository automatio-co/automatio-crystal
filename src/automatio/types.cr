require "json"

module Automatio
  # A task at automatio.ai.
  struct Task
    include JSON::Serializable

    @[JSON::Field(key: "jobId")]
    getter id : String

    # `running`, `completed`, `failed`, `cancelled` or `awaiting_input`.
    getter status : String

    # What the agent wrote, once the task is completed.
    getter result : String?

    @[JSON::Field(key: "creditsSpent")]
    @credits : Float64?

    # What the task has cost so far.
    def credits : Float64
      @credits || 0.0
    end

    def running? : Bool
      !status.in?("completed", "failed", "cancelled", "awaiting_input")
    end
  end

  # An answer in words.
  record Answer,
    text : String,
    # Pages the answer is based on, as the language model named them.
    sources : Array(String),
    task : Task do
    def to_s(io : IO) : Nil
      io << text
    end

    delegate credits, to: task
  end

  # An answer as rows of `T`.
  record Table(T),
    rows : Array(T),
    # Rows that came back without a value that `T` needs, or with one of another type. They are kept here so that a gap
    # is seen. Make a field nilable (`Float64?`) to accept rows without it.
    incomplete : Array(JSON::Any),
    # Pages the rows are based on, as the language model named them.
    sources : Array(String),
    task : Task do
    include Enumerable(T)

    def each(& : T ->) : Nil
      rows.each { |row| yield row }
    end

    delegate credits, to: task
  end

  # One result of `Client#search`.
  struct Hit
    include JSON::Serializable

    getter title : String
    getter url : String
    getter description : String?
  end
end
