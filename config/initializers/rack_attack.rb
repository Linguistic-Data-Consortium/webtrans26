class Rack::Attack
  # Off in test. The counters live in a MemoryStore created at boot, so they
  # carry across examples: a suite that signs in more than five times in twenty
  # seconds starts getting 429s and fails for a reason that has nothing to do
  # with what it is testing. Any suite that signs in once per test reaches that
  # in six tests. Disabling it here keeps test runs deterministic; the throttles
  # themselves are exercised by hand.
  self.enabled = false if Rails.env.test?

  ### Configure Cache ###

  # Use Rails cache for Rack::Attack
  # In production, consider using Redis for distributed rate limiting
  Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new

  ### Throttle Spammy Clients ###

  # Throttle all requests by IP (60 requests per minute)
  # Excludes static assets, and what has a limit of its own below
  throttle('req/ip', limit: 60, period: 1.minute) do |req|
    req.ip unless req.path.start_with?('/assets', '/vite', '/favicon', '/s3_links/', '/csp-report')
  end

  # Links to S3 files (S3LinksController): one for each file uploaded, and a few
  # for each kit opened. Counted with everything else, a folder of short
  # recordings would use up the minute's requests and take the rest of the page
  # down with it. This is still a ceiling on how fast anyone can collect them.
  throttle('s3_links/ip', limit: 300, period: 1.minute) do |req|
    req.ip if req.path.start_with?('/s3_links/')
  end

  # Reports from the browser of what it refused (CspReportsController). Sent
  # without anyone asking, so they don't count against the person; and by anyone,
  # so there's a limit to how much log they can fill.
  throttle('csp_reports/ip', limit: 20, period: 1.minute) do |req|
    req.ip if req.path == '/csp-report'
  end

  ### Prevent Brute-Force Login Attacks ###

  # Throttle POST requests to /session by IP address
  # Limit: 5 attempts per 20 seconds
  throttle('logins/ip', limit: 5, period: 20.seconds) do |req|
    if req.path == '/session' && req.post?
      req.ip
    end
  end

  # Throttle POST requests to /session by email param
  # Limit: 5 attempts per 20 seconds per email
  throttle('logins/email', limit: 5, period: 20.seconds) do |req|
    if req.path == '/session' && req.post?
      # Normalize email to prevent case bypasses
      req.params.dig('email_address').to_s.downcase.presence
    end
  end

  ### Prevent Password Reset Spam ###

  # Throttle password reset requests by IP
  # Limit: 3 attempts per 5 minutes
  throttle('password_resets/ip', limit: 3, period: 5.minutes) do |req|
    if req.path == '/passwords' && req.post?
      req.ip
    end
  end

  # Throttle password reset requests by email
  # Limit: 3 attempts per 5 minutes per email
  throttle('password_resets/email', limit: 3, period: 5.minutes) do |req|
    if req.path == '/passwords' && req.post?
      req.params.dig('email_address').to_s.downcase.presence
    end
  end

  ### API Rate Limiting ###

  # General API throttling (if you have API endpoints)
  # Limit: 300 requests per 5 minutes
  throttle('api/ip', limit: 300, period: 5.minutes) do |req|
    if req.path.start_with?('/api')
      req.ip
    end
  end

  ### Custom Throttle Response ###

  # Return 429 status code on throttle with helpful headers.
  #
  # The argument is a Rack::Attack::Request, not a raw env hash: rack-attack 6
  # calls `throttled_responder.call(request)` (attack.rb:125). Reading it as
  # env['rack.attack.match_data'] raised NoMethodError, so the first client to
  # hit a limit got a 500 instead of a 429 -- and nothing noticed, because the
  # only way to reach this code is to be throttled -- and rack-attack is off in
  # test (above), so no suite here reaches it at all. Found 2026-11-04 by a
  # suite elsewhere that signed in often enough to trip logins/ip. Anything
  # changed below is unverified by this repository's tests: exercise it by
  # hand.
  self.throttled_responder = lambda do |request|
    match_data = request.env['rack.attack.match_data']
    now = Time.now.to_i
    retry_after = match_data[:period] - (now % match_data[:period])

    headers = {
      'Content-Type' => 'application/json',
      'Retry-After' => retry_after.to_s,
      'X-RateLimit-Limit' => match_data[:limit].to_s,
      'X-RateLimit-Remaining' => '0',
      'X-RateLimit-Reset' => (now + retry_after).to_s
    }

    body = {
      error: 'Rate limit exceeded. Please try again later.',
      retry_after: retry_after
    }.to_json

    [429, headers, [body]]
  end

  ### Logging ###

  # Log blocked requests
  ActiveSupport::Notifications.subscribe('rack.attack') do |name, start, finish, request_id, payload|
    req = payload[:request]

    if [:throttle, :blocklist].include?(req.env['rack.attack.match_type'])
      Rails.logger.warn(
        "[Rack::Attack][#{req.env['rack.attack.match_type']}] " \
        "IP: #{req.ip} | " \
        "Path: #{req.path} | " \
        "Throttle: #{req.env['rack.attack.matched']}"
      )
    end
  end

  ### Blocklist ###

  # Block requests from known bad actors
  # Example: blocklist('block bad IPs') do |req|
  #   ['1.2.3.4', '5.6.7.8'].include?(req.ip)
  # end

  ### Safelist ###

  # Always allow requests from localhost in development
  safelist('allow localhost') do |req|
    req.ip == '127.0.0.1' || req.ip == '::1' if Rails.env.development?
  end
end
