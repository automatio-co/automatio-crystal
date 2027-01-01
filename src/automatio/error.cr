module Automatio
  # Base class of everything this shard raises.
  class Error < Exception
  end

  # automatio.ai could not be reached, or its answer was not readable.
  class ConnectionError < Error
  end

  # automatio.ai refused the call. The message says what to do about it.
  class RefusedError < Error
    # HTTP status, for example 401 for an unknown key or 402 for an account without credits.
    getter status : Int32

    def initialize(message : String, @status : Int32)
      super(message)
    end
  end

  # The next call was not started, because `Client#spent` reached `Client#max_credits`.
  class LimitError < Error
  end

  # Base class of the problems of one task.
  class TaskError < Error
    getter task : Task

    def initialize(message : String, @task : Task)
      super(message)
    end
  end

  # The task ended without an answer, or with one that has not the form that was asked for.
  class FailedError < TaskError
  end

  # The task is still running. It goes on at automatio.ai, `Client#task` with its id finds it later.
  class TimeoutError < TaskError
  end
end
