# What browsers refused to load or connect to, under the Content-Security-Policy
# (config/initializers/secure_headers.rb): one line in the log for each report.
#
# Two things show up here. Something the app needs that the policy doesn't
# allow, which would otherwise only be seen by the person it stopped. And a
# script that shouldn't be there, trying to reach somewhere it can't. Browser
# extensions cause some too, so one report on its own means little.
#
# In the log rather than the security log, which can't be deleted from: a
# browser sends these signed out as well as signed in, so anyone could send as
# many as they liked. For the same reason nothing in one is trusted, or kept
# whole. An address is cut down to its site, since a link to S3 is among the
# things that could be refused, and works for whoever has it.
class CspReportsController < ActionController::Base
  skip_forgery_protection # the browser sends it, without a token

  LIMIT = 10.kilobytes

  def create
    sent = JSON.parse(request.body.read(LIMIT).to_s)
    report = sent["csp-report"] if sent.is_a?(Hash)
    if report.is_a?(Hash)
      Rails.logger.warn("[security] csp_refused directive=#{word(report["effective-directive"] || report["violated-directive"])} " \
                        "to=#{site(report["blocked-uri"])} page=#{page(report["document-uri"])} ip=#{request.remote_ip.inspect}")
    end
    head :no_content
  rescue JSON::ParserError
    head :bad_request
  end

  private

  def word(value)
    value.to_s[/\A[a-z-]{1,40}/].inspect
  end

  # "https://example.org", or what stands in for an address: "inline", "eval".
  def site(value)
    (value.to_s[%r{\A[a-z]{1,10}://[A-Za-z0-9.:\[\]-]{1,100}}] || value.to_s[/\A[a-z-]{1,20}\z/]).inspect
  end

  # The path alone, and nothing in it long enough to be a token.
  def page(value)
    path = value.to_s[%r{\A[a-z]+://[^/]+(/[\w/.-]{0,200})}, 1]
    path&.gsub(%r{[^/]{25,}}, "[…]").inspect
  end
end
