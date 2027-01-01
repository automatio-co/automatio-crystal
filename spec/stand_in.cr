require "http/server"

# Plays automatio.ai on this computer. `answers` holds the results of the next tasks, `codes` refusals that come first.
class StandIn
  getter asked = [] of JSON::Any
  getter calls = [] of String
  getter keys = [] of String?
  property answers = [] of String
  getter codes = [] of {Int32, String, String?}
  property final = "completed"
  property polls = 1
  @left = {} of String => Int32
  @server : HTTP::Server
  @address : Socket::IPAddress

  def initialize
    @server = HTTP::Server.new { |context| handle(context) }
    @address = @server.bind_tcp("127.0.0.1", 0)
    spawn @server.listen
  end

  def url
    "http://#{@address}"
  end

  # Running tasks are done at the next look.
  def finish
    @left.transform_values! { 0 }
  end

  def close
    @server.close
  end

  private def handle(context)
    request, response = context.request, context.response
    calls << "#{request.method} #{request.path}"
    keys << request.headers["Authorization"]?
    response.content_type = "application/json"
    if code = codes.shift?
      response.status_code = code[0]
      code[2].try { |seconds| response.headers["Retry-After"] = seconds }
      response.print code[1]
      return
    end
    body = request.body.try(&.gets_to_end).presence
    case request.path
    when "/api/v1/agent"
      asked << JSON.parse(body.not_nil!)
      id = "job-#{asked.size}"
      @left[id] = polls
      response.print({jobId: id, status: "running"}.to_json)
    when %r(\A/api/v1/agent/job-(\d+)\z)
      id = request.path.split('/').last
      if (@left[id] -= 1) >= 0
        response.print({jobId: id, status: "running", creditsSpent: 3}.to_json)
      else
        response.print({jobId: id, status: final, creditsSpent: 21, result: answers[$1.to_i - 1]?}.to_json)
      end
    when "/api/v1/tools/web_search"
      asked << JSON.parse(body.not_nil!)
      response.print %({"success":true,"data":{"results":[{"title":"Crystal","url":"https://crystal-lang.org","description":null}]}})
    when "/api/v1/tools/web_read_url"
      asked << JSON.parse(body.not_nil!)
      response.print %({"success":true,"data":{"content":"# Title"}})
    else
      response.status_code = 404
    end
  end
end
