# frozen_string_literal: true

require "optparse"

module Crawlscope
  class Cli
    def self.start(argv, out: $stdout, err: $stderr, **options)
      new(argv, out: out, err: err, **options).call
    end

    def initialize(argv, out:, err:, configuration: Configuration.new, task: nil, invocation: :cli)
      @argv = Array(argv).dup
      @out = out
      @err = err
      @configuration = configuration
      @configuration.output = out
      @task = task
      @invocation = invocation
    end

    def call
      command = @argv.shift.to_s

      case command
      when "help", ""
        @out.puts(general_usage)
        0
      when "validate"
        run_validate
      when "ldjson"
        run_ldjson
      when "pagespeed"
        run_pagespeed
      when "link-map"
        run_link_map
      when "version", "--version", "-v"
        @out.puts(Crawlscope::VERSION)
        0
      else
        @err.puts("Unknown command: #{command}")
        @err.puts("")
        @err.puts(general_usage)
        1
      end
    rescue OptionParser::ParseError, ConfigurationError, ArgumentError => error
      @err.puts(error.message)
      @err.puts("")
      @err.puts(general_usage)
      1
    rescue ValidationError => error
      @err.puts(error.message)
      1
    end

    private

    def general_usage
      <<~TEXT
        Usage:
          crawlscope validate --url https://example.com [options]
          crawlscope ldjson --url https://example.com/page [options]
          crawlscope link-map --url https://example.com [options]
          crawlscope link-map diff BEFORE.json AFTER.json
          crawlscope pagespeed --url https://example.com/page [options]
          crawlscope version

        Commands:
          validate    Audit URLs for metadata, structured data, uniqueness, and links
          ldjson      Validate structured data on one or more URLs
          link-map    Inspect and compare internal link graphs
          pagespeed   Measure Lighthouse performance and Core Web Vitals
          version     Print the gem version
      TEXT
    end

    def run_pagespeed
      urls = []
      strategy = "mobile"
      options = {}
      parser = OptionParser.new do |opts|
        opts.banner = "Usage: crawlscope pagespeed [--url URL | --sitemap PATH_OR_URL] [options]"
        opts.on("--sitemap PATH_OR_URL", "Local sitemap or remote index") { |path| options[:sitemap_path] = path }
        opts.on("--base-url URL", "Public origin for sitemap entries") { |url| options[:base_url] = url }
        opts.on("--max-pages COUNT", Integer, "Maximum sitemap pages (default 5)") { |limit| options[:max_pages] = limit }
        opts.on("--url URL", "Public page sent to Google (repeatable)") { |url| urls << url }
        opts.on("--strategy DEVICE", PageSpeed::DEVICES.keys, "Device (default mobile)") { |device| strategy = device }
        opts.on("-h", "--help", "Show PageSpeed options") do
          @out.puts(opts)
          return 0
        end
      end
      parser.parse!(@argv)
      raise ConfigurationError, "Unexpected PageSpeed arguments" unless @argv.empty?

      options[:sitemap_path] ||= normalized_string(ENV["SITEMAP"]) if urls.empty?
      report = PageSpeed.new(strategy: strategy, configuration: @configuration).call(urls: urls, **options)
      @out.puts(JSON.generate(report.to_h))
      report.ok? ? 0 : 1
    end

    def run_link_map
      return diff_link_maps if @argv.first == "diff"

      options = {base_url: normalized_string(ENV["URL"]), sitemap_path: normalized_string(ENV["SITEMAP"])}
      output = {}
      manifest_path = inventory_path = nil

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: crawlscope link-map --url https://example.com [options]"
        opts.on("--url URL", "Site origin") { |value| options[:base_url] = value }
        opts.on("--sitemap PATH_OR_URL", "Local or same-origin sitemap") { |value| options[:sitemap_path] = value }
        opts.on("--root URL", "Entry root (repeatable, default /)") { |value| (options[:roots] ||= []) << value }
        opts.on("--path PREFIX", "Allowed path prefix (repeatable)") { |value| (options[:paths] ||= []) << value }
        opts.on("--exclude-path PREFIX", "Excluded path prefix (repeatable)") { |value| (options[:exclude_paths] ||= []) << value }
        opts.on("--inventory PATH", "Additional URLs, one per line or in a CSV URL column") { |value| inventory_path = value }
        opts.on("--manifest PATH", "Expected links and page metadata as JSON") { |value| manifest_path = value }
        opts.on("--max-pages COUNT", Integer, "Cap starting page requests") { |value| options[:max_pages] = value }
        opts.on("--max-edges COUNT", Integer, "Cap stored link occurrences") { |value| options[:max_edges] = value }
        opts.on("--follow-limit COUNT", Integer, "Maximum additional link-discovered pages") { |value| options[:follow_limit] = value }
        opts.on("--follow-depth COUNT", Integer, "Deepest newly discovered page to fetch") { |value| options[:follow_depth] = value }
        opts.on("--format FORMAT", %w[json csv dot text], "Output format (default json)") { |value| output[:format] = value }
        opts.on("--table TABLE", %w[nodes occurrences pairs expected_edges issues], "CSV table (default occurrences)") { |value| output[:table] = value }
        opts.on("--view VIEW", %w[all contextual], "Link view (default all)") { |value| output[:view] = value }
        opts.on("--cluster NAME", "Show links involving this topic cluster") { |value| output[:cluster] = value }
        opts.on("--priority", "Show links involving priority pages") { output[:priority] = true }
        opts.on("-h", "--help", "Show link-map options") do
          @out.puts(opts)
          return 0
        end
      end
      parser.parse!(@argv)
      raise ConfigurationError, "Unexpected link map arguments" unless @argv.empty?

      options[:manifest] = read_link_map_json(manifest_path) if manifest_path
      options[:inventory] = read_link_map_inventory(inventory_path) if inventory_path
      task.link_map(**options).write(@out, sitemap_path: options[:sitemap_path] || @configuration.sitemap_path, invocation: @invocation, **output)
      0
    rescue SystemCallError
      raise ConfigurationError, "Unable to read link map input"
    end

    def diff_link_maps
      @argv.shift
      raise ConfigurationError, "Usage: crawlscope link-map diff BEFORE.json AFTER.json" unless @argv.size == 2

      before, after = @argv.map { |path| read_link_map_json(path) }
      @out.puts(JSON.generate(LinkMap::Report.diff(before, after)))
      0
    end

    def read_link_map_json(path)
      require "json"
      JSON.parse(File.read(path))
    rescue JSON::ParserError, SystemCallError
      raise ConfigurationError, "Unable to read link map JSON input"
    end

    def read_link_map_inventory(path)
      return File.readlines(path, chomp: true).map(&:strip).reject(&:empty?) unless File.extname(path).casecmp?(".csv")

      require "csv"
      csv = CSV.read(path, headers: true, encoding: "bom|utf-8")
      header = csv.headers.find { |name| %w[url page pages].include?(name.to_s.strip.downcase) || name.to_s.strip.casecmp?("top pages") }
      raise ConfigurationError, "Link map inventory CSV needs a URL, Page, or Top pages header" unless header

      csv[header].compact.map(&:strip).reject(&:empty?)
    rescue CSV::MalformedCSVError
      raise ConfigurationError, "Unable to read link map inventory CSV"
    end

    def run_ldjson
      options = {
        debug: env_enabled?("DEBUG"),
        renderer: resolved_renderer,
        report_path: normalized_string(ENV["REPORT_PATH"]),
        summary: env_enabled?("SUMMARY"),
        timeout_seconds: resolved_integer("TIMEOUT", default: @configuration.timeout_seconds, minimum: 1),
        urls: resolved_urls_from_env
      }

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: crawlscope ldjson --url https://example.com/page [options]"

        opts.on("--url URL", "Validate one URL (repeatable)") do |value|
          options[:urls] << value.strip
        end

        opts.on("--debug", "Print detected structured data") do
          options[:debug] = true
        end

        opts.on("--summary", "Print grouped summary output") do
          options[:summary] = true
        end

        opts.on("--report-path PATH", "Write a JSON report to PATH") do |value|
          options[:report_path] = value
        end

        opts.on("--renderer NAME", "Use http or browser rendering") do |value|
          options[:renderer] = value.to_sym
        end

        opts.on("--timeout SECONDS", Integer, "Set request timeout") do |value|
          options[:timeout_seconds] = integer_option(value, minimum: 1, name: "timeout")
        end

        opts.on("--network-idle-timeout SECONDS", Integer, "Set browser network idle timeout") do |value|
          @configuration.network_idle_timeout_seconds = integer_option(value, minimum: 1, name: "network-idle-timeout")
        end
      end

      parser.parse!(@argv)

      urls = options[:urls].map(&:strip).reject(&:empty?)
      urls = default_urls if urls.empty?
      raise ConfigurationError, "Crawlscope URL is not configured" if urls.empty?

      configure_renderer(options[:renderer])

      result = task.validate_json_ld(
        urls: urls,
        debug: options[:debug],
        renderer: options[:renderer],
        report_path: options[:report_path],
        summary: options[:summary],
        timeout_seconds: options[:timeout_seconds]
      )

      result.ok? ? 0 : 1
    end

    def run_validate
      options = {
        link_map: ENV["LINK_MAP"] != "0",
        url: normalized_string(ENV["URL"]),
        rule_names: normalized_string(ENV["RULES"]),
        sitemap_path: normalized_string(ENV["SITEMAP"])
      }

      configure_renderer(resolved_renderer)
      @configuration.concurrency = resolved_concurrency
      fetch_executor_configured = !normalized_string(ENV["FETCH_EXECUTOR"]).nil?
      @configuration.fetch_executor = resolved_fetch_executor
      @configuration.network_idle_timeout_seconds = resolved_integer("NETWORK_IDLE_TIMEOUT", default: @configuration.network_idle_timeout_seconds, minimum: 1)
      @configuration.timeout_seconds = resolved_integer("TIMEOUT", default: @configuration.timeout_seconds, minimum: 1)

      parser = OptionParser.new do |opts|
        opts.banner = "Usage: crawlscope validate --url https://example.com [options]"

        opts.on("--url URL", "Set the site URL") do |value|
          options[:url] = value
        end

        opts.on("--sitemap PATH_OR_URL", "Set the sitemap path or URL") do |value|
          options[:sitemap_path] = value
        end

        opts.on("--rules CSV", "Run a subset of rules, for example metadata,links") do |value|
          options[:rule_names] = value
        end

        opts.on("--[no-]link-map", "Show the link map from validation pages (default on)") do |value|
          options[:link_map] = value
        end

        opts.on("--renderer NAME", "Use http or browser rendering") do |value|
          configure_renderer(value.to_sym)
        end

        opts.on("--timeout SECONDS", Integer, "Set request timeout") do |value|
          @configuration.timeout_seconds = integer_option(value, minimum: 1, name: "timeout")
        end

        opts.on("--network-idle-timeout SECONDS", Integer, "Set browser network idle timeout") do |value|
          @configuration.network_idle_timeout_seconds = integer_option(value, minimum: 1, name: "network-idle-timeout")
        end

        opts.on("--concurrency COUNT", Integer, "Set crawl concurrency") do |value|
          @configuration.concurrency = integer_option(value, minimum: 1, name: "concurrency")
        end

        opts.on("--fetch-executor NAME", "Use threaded or async fetch execution") do |value|
          fetch_executor_configured = true
          @configuration.fetch_executor = value
        end
      end

      parser.parse!(@argv)
      @configuration.fetch_executor = :threaded if @configuration.renderer == :browser && !fetch_executor_configured

      result = task(link_map: options[:link_map]).validate(
        base_url: options[:url],
        sitemap_path: options[:sitemap_path],
        rule_names: options[:rule_names]
      )

      result.ok? ? 0 : 1
    end

    def configure_renderer(renderer)
      @configuration.renderer = renderer
    end

    def env_enabled?(name)
      ENV[name].to_s == "1"
    end

    def integer_option(value, minimum:, name:)
      integer = value.is_a?(Integer) ? value : Integer(value, 10)
      raise ArgumentError, "#{name} must be >= #{minimum}" if integer < minimum

      integer
    rescue ArgumentError => error
      raise error if error.message == "#{name} must be >= #{minimum}"

      raise ArgumentError, "#{name} must be an integer >= #{minimum}"
    end

    def normalized_string(value)
      normalized = value.to_s.strip
      normalized.empty? ? nil : normalized
    end

    def resolved_concurrency
      configured_concurrency = resolved_integer("CONCURRENCY", default: @configuration.concurrency, minimum: 1)

      if @configuration.renderer == :browser && normalized_string(ENV["CONCURRENCY"]).nil?
        browser_concurrency = @configuration.browser_concurrency

        if configured_concurrency > browser_concurrency
          @configuration.output.puts("Default JS concurrency capped at #{browser_concurrency}. Set CONCURRENCY to override.")
          browser_concurrency
        else
          configured_concurrency
        end
      else
        configured_concurrency
      end
    end

    def resolved_fetch_executor
      configured_executor = normalized_string(ENV["FETCH_EXECUTOR"])
      return configured_executor if configured_executor
      return :threaded if @configuration.renderer == :browser

      @configuration.fetch_executor
    end

    def resolved_integer(name, default:, minimum:)
      raw_value = normalized_string(ENV[name])
      return default if raw_value.nil?

      integer_option(raw_value, minimum: minimum, name: name.downcase.tr("_", "-"))
    end

    def resolved_renderer
      renderer = normalized_string(ENV["RENDERER"])
      return renderer.to_sym if renderer

      env_enabled?("JS") ? :browser : :http
    end

    def resolved_urls_from_env
      raw_urls = normalized_string(ENV["URL"])
      return [] if raw_urls.nil?

      raw_urls.split(";").map(&:strip).reject(&:empty?)
    end

    def default_urls
      [normalized_string(@configuration.base_url) || "http://localhost:3000"]
    end

    def task(link_map: true)
      @task ||= Run.new(configuration: @configuration, reporter: Reporter.new(io: @out, link_map: link_map,
        invocation: @invocation, pagination_parameters: @configuration.pagination_parameters))
    end
  end
end
