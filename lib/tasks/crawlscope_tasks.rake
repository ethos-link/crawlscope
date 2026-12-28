namespace :crawlscope do
  desc "Validate URLs with all default Crawlscope rules. Args: [url,sitemap,rules]. ENV: URL, SITEMAP, RULES, LINK_MAP=0, JS=1, TIMEOUT, NETWORK_IDLE_TIMEOUT, CONCURRENCY, FETCH_EXECUTOR"
  task :validate, [:url, :sitemap, :rules] => :environment do |_task, args|
    Crawlscope::RakeTasks.validate(url: args[:url], sitemap_path: args[:sitemap], rule_names: args[:rules])
  end

  desc "Export the internal link map (JSON, CSV, DOT, or text). Args: [url,sitemap,format,table]. ENV: URL, SITEMAP"
  task :link_map, [:url, :sitemap, :format, :table] => :environment do |_task, args|
    Crawlscope::RakeTasks.link_map(url: args[:url], sitemap_path: args[:sitemap], format: args[:format], table: args[:table])
  end

  desc "Measure URLs or a sitemap with PageSpeed and optional CrUX. ENV: URL, SITEMAP, MAX_PAGES, CRAWLSCOPE_GOOGLE_API_KEY"
  task :pagespeed, [:url, :strategy] => :environment do |_task, args|
    urls = (args[:url] || ENV["URL"]).to_s.split(";").map(&:strip)
    argv = urls.flat_map { |url| ["--url", url] }
    argv.push("--strategy", args[:strategy]) if args[:strategy]
    argv.push("--max-pages", ENV["MAX_PAGES"]) if ENV["MAX_PAGES"]
    Crawlscope::RakeTasks.run("pagespeed", argv: argv)
  end

  namespace :validate do
    desc "Directly validate JSON-LD on one URL. Args: [url]. ENV: URL (semicolon-separated), DEBUG=1, JS=1, TIMEOUT, NETWORK_IDLE_TIMEOUT, REPORT_PATH, SUMMARY=1"
    task :ldjson, [:url] => :environment do |_task, args|
      Crawlscope::RakeTasks.ldjson(urls: args[:url])
    end

    desc "Validate URLs with the indexability rule. Args: [url,sitemap]. ENV: URL, SITEMAP, JS=1"
    task :indexability, [:url, :sitemap] => :environment do |_task, args|
      Crawlscope::RakeTasks.validate_rule("indexability", url: args[:url], sitemap_path: args[:sitemap])
    end

    desc "Validate URLs with the metadata rule. Args: [url,sitemap]. ENV: URL, SITEMAP, JS=1"
    task :metadata, [:url, :sitemap] => :environment do |_task, args|
      Crawlscope::RakeTasks.validate_rule("metadata", url: args[:url], sitemap_path: args[:sitemap])
    end

    desc "Validate sitemap URLs with the structured_data rule. Args: [url,sitemap]. ENV: URL, SITEMAP, JS=1"
    task :structured_data, [:url, :sitemap] => :environment do |_task, args|
      Crawlscope::RakeTasks.validate_rule("structured_data", url: args[:url], sitemap_path: args[:sitemap])
    end

    desc "Validate URLs with the uniqueness rule. Args: [url,sitemap]. ENV: URL, SITEMAP, JS=1"
    task :uniqueness, [:url, :sitemap] => :environment do |_task, args|
      Crawlscope::RakeTasks.validate_rule("uniqueness", url: args[:url], sitemap_path: args[:sitemap])
    end

    desc "Validate URLs with the content_quality rule. Args: [url,sitemap]. ENV: URL, SITEMAP, JS=1"
    task :content_quality, [:url, :sitemap] => :environment do |_task, args|
      Crawlscope::RakeTasks.validate_rule("content_quality", url: args[:url], sitemap_path: args[:sitemap])
    end

    desc "Validate URLs with the links rule. Args: [url,sitemap]. ENV: URL, SITEMAP, JS=1"
    task :links, [:url, :sitemap] => :environment do |_task, args|
      Crawlscope::RakeTasks.validate_rule("links", url: args[:url], sitemap_path: args[:sitemap])
    end
  end
end
