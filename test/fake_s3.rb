require "openssl"
require "socket"

# A stand-in for S3 that a real browser can talk to: one bucket in memory, over
# TLS on this machine, answering the few requests this app's links make. The
# browser reaches it as it would S3 — another origin, so with CORS — and
# +requests+ is what it was asked, exactly as it was asked, since a presigned
# URL only works if the browser sends the path it was given.
#
# It checks no signatures; that part is the SDK's and S3's.
class FakeS3
  attr_reader :requests, :files

  def self.run
    s3 = new
    yield s3
  ensure
    s3&.stop
  end

  def initialize
    @files = {}
    @requests = []
    @tcp = TCPServer.new("127.0.0.1", 0)
    @server = OpenSSL::SSL::SSLServer.new(@tcp, tls)
    @thread = Thread.new do
      loop do
        Thread.new(@server.accept) { |socket| serve(socket) }
      rescue OpenSSL::SSL::SSLError
        next # a connection given up on; the next may be fine
      rescue IOError, Errno::EBADF
        break # stopped
      end
    end
  end

  # What the AWS SDK needs to be pointed here instead of at S3.
  def config
    { endpoint: "https://127.0.0.1:#{@tcp.addr[1]}", force_path_style: true, ssl_verify_peer: false }
  end

  def stop
    @thread.kill
    @tcp.close
  end

  private

  def tls
    key = OpenSSL::PKey::RSA.new(2048)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = 1
    cert.subject = cert.issuer = OpenSSL::X509::Name.parse("/CN=127.0.0.1")
    cert.public_key = key.public_key
    cert.not_before = 1.day.ago
    cert.not_after = 1.day.from_now
    cert.sign(key, OpenSSL::Digest.new("SHA256"))
    OpenSSL::SSL::SSLContext.new.tap { |c| c.cert, c.key = cert, key }
  end

  def serve(socket)
    line = socket.gets or return
    verb, target, = line.split(" ")
    headers = {}
    while (h = socket.gets&.chomp).present?
      name, value = h.split(": ", 2)
      headers[name.downcase] = value
    end
    body = socket.read(headers["content-length"].to_i)
    @requests << { verb: verb, target: target, headers: headers }
    status, extra, reply = answer(verb, target, headers, body)
    all = { "Content-Length" => reply.bytesize, "Connection" => "close",
            "Access-Control-Allow-Origin" => headers["origin"] || "*" }.merge(extra)
    socket.write("HTTP/1.1 #{status}\r\n#{all.map { |k, v| "#{k}: #{v}\r\n" }.join}\r\n")
    socket.write(reply) unless verb == "HEAD"
  rescue OpenSSL::SSL::SSLError, SystemCallError
    nil # the browser hung up
  ensure
    socket.close
  end

  def answer(verb, target, headers, body)
    path, query = target.split("?", 2)
    key = CGI.unescape(path.gsub("+", "%2B")).split("/", 3)[2]
    query = Rack::Utils.parse_query(query)
    case verb
    when "OPTIONS"
      [ "200 OK", { "Access-Control-Allow-Methods" => "GET, PUT, HEAD",
                    "Access-Control-Allow-Headers" => headers["access-control-request-headers"].to_s }, "" ]
    when "PUT"
      @files[key] = body
      [ "200 OK", {}, "" ]
    when "GET", "HEAD"
      return listing(query["prefix"]) if query["list-type"]
      return [ "404 Not Found", {}, "<Error><Code>NoSuchKey</Code></Error>" ] unless @files.key?(key)
      part(@files[key], headers["range"])
    end
  end

  def listing(prefix)
    found = @files.keys.grep(/\A#{Regexp.escape(prefix)}/).min
    contents = "<Contents><Key>#{CGI.escapeHTML(found)}</Key></Contents>" if found
    [ "200 OK", { "Content-Type" => "application/xml" }, "<ListBucketResult>#{contents}</ListBucketResult>" ]
  end

  def part(file, range)
    type = { "Content-Type" => "audio/wav", "Accept-Ranges" => "bytes" }
    first, last = range.to_s[/bytes=(\d+-\d*)/, 1]&.split("-")&.map(&:to_i)
    return [ "200 OK", type, file ] unless first
    last = [ last || file.bytesize - 1, file.bytesize - 1 ].min
    [ "206 Partial Content", type.merge("Content-Range" => "bytes #{first}-#{last}/#{file.bytesize}"),
      file.byteslice(first..last) ]
  end
end
