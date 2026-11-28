# frozen_string_literal: true

require "concurrent"
require "faraday"
require "faraday/follow_redirects"
require "nokogiri"

module Crawlscope
  class Http
    MAX_REDIRECTS = 5
    USER_AGENT = "Mozilla/5.0 (compatible; Crawlscope/1.0)"
    BodyLimitExceeded = Class.new(Error)

    def initialize(base_url:, timeout_seconds:, adapter: nil, profile_token: nil, follow_redirects: true)
      @base_url = base_url
      @timeout_seconds = timeout_seconds
      @adapter = adapter
      @profile_token = profile_token
      @follow_redirects = follow_redirects
      @connections_by_thread = Concurrent::Map.new
    end

    def close
      @connections_by_thread.each_value do |connection|
        connection.close if connection.respond_to?(:close)
      end

      @connections_by_thread.clear
    end

    def fetch(url, max_body_bytes: nil, parse_html: true)
      streamed_body = +"".b if max_body_bytes
      response = connection.get(url) do |request|
        request.headers["User-Agent"] = USER_AGENT
        if max_body_bytes
          request.options.on_data = lambda do |chunk, size, _env|
            raise BodyLimitExceeded, "Response exceeded its byte limit" if size > max_body_bytes

            streamed_body.clear if size == chunk.bytesize
            streamed_body << chunk
          end
        end
        RequestHeaders.add_profile_token(
          request.headers,
          url: url,
          base_url: @base_url,
          profile_token: @profile_token
        )
      end

      final_url = response.env.url.to_s
      final_url = url if final_url.empty?
      headers = response.headers.to_h
      body = streamed_body || response.body.to_s
      doc = if parse_html && response.status == 200 && html_response?(headers)
        Nokogiri::HTML(body, nil, streamed_body ? charset(headers) : nil)
      end

      Page.new(
        url: url,
        normalized_url: Url.normalize(url, base_url: @base_url),
        final_url: final_url,
        normalized_final_url: Url.normalize(final_url, base_url: @base_url),
        status: response.status,
        headers: headers,
        body: body,
        doc: doc
      )
    rescue Faraday::Error, SocketError, SystemCallError, Timeout::Error, BodyLimitExceeded => error
      Page.new(
        url: url,
        normalized_url: Url.normalize(url, base_url: @base_url),
        final_url: url,
        normalized_final_url: Url.normalize(url, base_url: @base_url),
        status: nil,
        headers: {},
        body: nil,
        doc: nil,
        error: "#{error.class}: #{error.message}"
      )
    end

    private

    def connection
      @connections_by_thread.compute_if_absent(Thread.current.object_id) do
        Faraday.new do |faraday|
          if @follow_redirects
            faraday.response(
              :follow_redirects,
              limit: MAX_REDIRECTS,
              callback: RequestHeaders.method(:strip_profile_token_on_cross_origin_redirect)
            )
          end
          faraday.options.timeout = @timeout_seconds
          faraday.options.open_timeout = @timeout_seconds
          faraday.adapter @adapter if @adapter
        end
      end
    end

    def html_response?(headers)
      type = content_type(headers)
      type.empty? || type.include?("text/html")
    end

    def charset(headers)
      label = content_type(headers)[/;\s*charset\s*=\s*["']?([\w.-]+)/i, 1]
      Encoding.find(label).name if label
    rescue ArgumentError
      nil
    end

    def content_type(headers)
      headers["content-type"] || headers.find { |key, _value| key.to_s.casecmp("content-type").zero? }&.last.to_s
    end
  end
end
