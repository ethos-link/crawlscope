# frozen_string_literal: true

require "test_helper"
require "stringio"

class CrawlscopeLinkMapTest < Minitest::Test
  ORIGIN = "https://example.com"

  def setup
    WebMock.reset!
    @directory = Dir.mktmpdir
    @sitemap = File.join(@directory, "sitemap.xml")
    stub_request(:get, "#{ORIGIN}/robots.txt").to_return(status: 404)
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_sitemap_graph_records_occurrences_diagnostics_and_independent_shortest_depths
    sitemap("/", "/catalog/", "/priority", "/orphan", "/cluster-a", "/cluster-b", "/old", "/gone", "/noindex", "/failed", "/nofollow-only")
    html("/", <<~HTML)
      <nav><a href="/catalog/">Catalog</a><a href="/nofollow-only" rel="nofollow">Hidden from traversal</a></nav>
      <main><a href="/catalog/#details"><img alt="Ver catálogo" src="/image.jpg"></a>
      <a href="/catalog/">Browse</a><a href="/old">Old</a><a href="/gone">Gone</a></main>
      <footer><a href="/noindex">Terms</a></footer>
      <aside><a href="/priority?utm_campaign=private-tracking">Promo</a></aside>
      <a href="https://other.example/private">External</a>
    HTML
    html("/catalog/", '<main><a href="../priority">Priority</a><a href="/">Home</a></main>')
    html("/priority", '<link rel="canonical" href="/catalog/"><h1>Priority</h1>')
    html("/orphan", "<h1>Orphan</h1>")
    html("/cluster-a", '<main><a href="/cluster-b">Next</a></main>')
    html("/cluster-b", '<main><a href="/cluster-a">Back</a></main>')
    stub_request(:get, "#{ORIGIN}/old").to_return(status: 302, headers: {"Location" => "/catalog/"})
    stub_request(:get, "#{ORIGIN}/gone").to_return(status: 404)
    html("/noindex", '<meta name="robots" content="noindex">')
    html("/nofollow-only", "<h1>Unreached</h1>")
    stub_request(:get, "#{ORIGIN}/failed").to_timeout

    settings = {
      inventory: ["/priority", "/search-console-only", "https://outside.example/private"],
      manifest: {
        pages: {"/priority" => {priority: true, cluster: "products", page_type: "guide"}},
        edges: [
          {source: "/", target: "/priority", type: "recommendation", reason: "Useful starting point", position: "main"},
          {source: "/failed", target: "/priority", type: "related", reason: "Related product"},
          {source: "/", target: "/orphan", type: "navigation", reason: "Help users", approved_exception: "Archived"}
        ]
      }
    }
    report = crawl(**settings)
    data = report.to_h
    nodes = data[:nodes].to_h { |node| [node[:url].delete_prefix(ORIGIN), node] }
    expected_depths = {
      "/" => 0, "/catalog/" => 1, "/old" => 1, "/priority" => 2, "/noindex" => 1
    }
    assert_equal expected_depths, nodes.filter_map { |path, node| [path, node[:click_depth]] unless node[:click_depth].nil? }.to_h
    assert nodes["/orphan"][:sitemap_only]
    assert_equal [[url("/cluster-a"), url("/cluster-b")]], data[:unreachable_clusters]
    assert_equal "fetch_failed", nodes["/failed"][:coverage]
    assert_equal "unobserved", nodes["/search-console-only"][:coverage]
    assert_equal false, nodes["/noindex"][:indexable]
    assert_equal false, nodes["/priority"][:indexable]
    assert_equal 1, nodes["/priority"][:contextual_inbound_sources]
    assert_equal [302, 200, url("/catalog/")], nodes["/old"].values_at(:status, :resolved_status, :resolved_url)
    assert_includes data[:issues].map { |issue| issue[:code] }, :broken_target
    missing = data[:issues].find { |issue| issue[:code] == :missing_expected_edge }
    assert_equal url("/"), missing[:url]
    assert_equal url("/priority"), missing[:details][:target_url]
    assert_equal %w[excepted missing unknown], data[:expected_edges].map { |edge| edge[:state] }
    assert_equal 1, data[:exclusions]["inventory:outside_origin"]
    refute_includes JSON.generate(data), "private-tracking"

    pair = data[:pairs].find { |edge| edge.values_at(:source_url, :target_url) == [url("/"), url("/catalog/")] }
    assert_equal [3, 2], pair.values_at(:occurrences, :contextual_occurrences)
    image = data[:occurrences].find { |edge| edge[:image_alt] == "Ver catálogo" }
    assert_equal ["/catalog/", "main", true], image.values_at(:raw_href, :position, :contextual)
    assert_equal %w[footer main nav sidebar], data[:occurrences].select { |edge| edge[:source_url] == url("/") }.map { |edge| edge[:position] }.uniq.sort
    assert_equal [url("/catalog/"), url("/priority")], report.to_h(view: :contextual, priority: true, cluster: "products")[:occurrences].first.values_at(:source_url, :target_url)
    assert_equal JSON.generate(data), JSON.generate(crawl(**settings).to_h)
  end

  def test_bounded_follow_respects_entry_connectivity_robots_scope_and_caps
    sitemap("/", "/unreachable", "/failed")
    stub_request(:get, url("/robots.txt")).to_return(body: <<~ROBOTS)
      User-agent: *
      Disallow: /a
      User-agent: Crawlscope
      Disallow: /private*
      Allow: /private-public$
      Disallow: /%73ecret
    ROBOTS
    html("/", <<~HTML)
      <a href="/a">A</a><a href="/private">Private</a><a href="/private-public">Allowed by robots</a>
      <a href="/secret">Secret</a><a href="/removed">Out of scope</a>
      <a href="/unsupported" rel="nofollow">Nofollow</a>
      <a href="/tracked?token=do-not-export">Tracked</a>
    HTML
    html("/unreachable", '<a href="/undiscovered">Undiscovered</a>')
    stub_request(:get, url("/failed")).to_return(status: 307, headers: {"Location" => "https://other.example/nope"})
    html("/a", '<a href="/deep">Deep</a>')
    html("/private-public", "<h1>Public</h1>")

    bounded = crawl(follow_limit: 2, follow_depth: 1, exclude_paths: ["/removed"]).to_h
    nodes = bounded[:nodes].to_h { |node| [node[:url], node] }
    assert_equal 1, nodes[url("/a")][:click_depth]
    assert_equal 1, nodes[url("/private-public")][:click_depth]
    assert_equal "robots_disallowed", nodes[url("/private")][:coverage]
    assert_equal "robots_disallowed", nodes[url("/secret")][:coverage]
    assert_equal "outside_origin", nodes[url("/failed")][:redirect_exclusion]
    assert_equal "unobserved", nodes[url("/deep")][:coverage]
    assert_equal "unobserved", nodes[url("/undiscovered")][:coverage]
    refute nodes.key?(url("/removed"))
    %w[/deep /private /secret /removed /unsupported /undiscovered /tracked?token=do-not-export].each do |path|
      assert_not_requested(:get, url(path))
    end
    assert_not_requested(:get, "https://other.example/nope")
    refute_includes JSON.generate(bounded), "do-not-export"

    limited = crawl(follow_limit: 1, follow_depth: 2, exclude_paths: ["/removed"]).to_h
    assert_equal ["page_limit"], limited[:nodes].select { |node| node[:url] == url("/private-public") }.map { |node| node[:coverage] }
    assert_requested(:get, url("/private-public"), times: 1)
  end

  def test_cli_exports_csv_and_dot_and_diffs_a_real_link_edit
    sitemap("/", "/priority")
    html("/", '<nav><a href="/priority">Priority</a></nav>')
    html("/priority", "<h1>Priority</h1>")
    manifest = File.join(@directory, "links.json")
    inventory = File.join(@directory, "pages.csv")
    File.write(manifest, JSON.generate(
      pages: {"/priority" => {priority: true}},
      edges: [{source: "/", target: "/priority", type: "next_step", position: "main", reason: "Guide readers"}]
    ))
    File.write(inventory, "Top pages,Clicks\n#{url("/priority")},12\n")
    options = ["--manifest", manifest, "--inventory", inventory]
    before = cli(*options)
    html("/", '<nav><a href="/priority">Priority</a></nav><main><a href="/priority">=HYPERLINK()</a></main>')
    after = cli(*options)
    assert JSON.parse(after)["nodes"].find { |node| node["url"] == url("/priority") }["inventory"]

    paths = [before, after].each_with_index.map do |snapshot, index|
      path = File.join(@directory, "#{index}.json")
      File.write(path, snapshot)
      path
    end
    diff = JSON.parse(cli("diff", *paths))
    assert_equal 1, diff.dig("nodes", "changed", 0, "after", "contextual_inbound_sources")
    assert_equal 2, diff.dig("pairs", "changed", 0, "after", "occurrences")
    assert_equal 1, diff.dig("pairs", "changed", 0, "after", "contextual_occurrences")
    assert_equal "observed", diff.dig("expected_edges", "changed", 0, "after", "state")

    csv = CSV.parse(cli("--format", "csv", "--view", "contextual"), headers: true)
    assert_equal 1, csv.size
    assert_equal "'=HYPERLINK()", csv.first["anchor_text"]
    assert_includes cli("--format", "dot"), "\"#{url("/")}\" -> \"#{url("/priority")}\" [label=\"2\"]"
    assert_includes cli("--format", "text"), "Public HTTP crawl"
  end

  def test_edge_limit_only_makes_truncated_sources_inconclusive
    sitemap("/", "/a", "/b")
    html("/", '<main><a href="/a">A</a><a href="/b">B</a></main>')
    html("/a", "<h1>A</h1>")
    html("/b", "<h1>B</h1>")
    manifest = {
      edges: [
        {source: "/", target: "/b", type: "next_step", reason: "Review B"},
        {source: "/a", target: "/b", type: "next_step", reason: "Review B"}
      ]
    }

    report = crawl(max_edges: 1, manifest: manifest).to_h
    nodes = report[:nodes].to_h { |node| [node[:url], node] }
    assert_equal false, nodes[url("/")][:outgoing_complete]
    assert_equal true, nodes[url("/a")][:outgoing_complete]
    assert_equal %w[unknown missing], report[:expected_edges].map { |edge| edge[:state] }
    assert_equal 1, report[:exclusions]["link:edge_limit"]
  end

  def test_validate_shows_link_map_from_already_fetched_pages_and_preserves_failure_status
    sitemap("/", "/guide", "/orphan", "/missing")
    html("/", '<nav><a href="/guide">Guide</a></nav>')
    html("/guide", "<h1>Guide</h1>")
    html("/orphan", "<h1>Orphan</h1>")
    stub_request(:get, url("/missing")).to_return(status: 404)
    arguments = ["validate", "--url", ORIGIN, "--sitemap", @sitemap, "--rules", "indexability"]

    summary = StringIO.new
    assert_equal 1, Crawlscope::Cli.start(arguments, out: summary, err: StringIO.new)
    assert_includes summary.string, "HTML fetched during validation"
    assert_match(/Sitemap URLs reached\s+2 \/ 4/, summary.string)
    assert_match(/HTML URLs with no observed path\s+1/, summary.string)
    assert_match(/Sitemap URLs without verified HTML\s+1/, summary.string)
    assert_match(/Unique internal link pairs\s+1/, summary.string)
    assert_match(/Pages with no contextual inlinks\s+2/, summary.string)
    assert_includes summary.string, "Coverage is partial"
    assert_includes summary.string, "--format csv --table nodes > nodes.csv"
    assert_includes summary.string, "--format dot > links.dot"
    assert_includes summary.string, "sfdp -Gsplines=line -Tsvg links.dot -o links.svg"
    assert_not_requested(:get, url("/robots.txt"))
    %w[/ /guide /orphan /missing].each do |path|
      assert_requested(:get, url(path), times: 1)
    end

    normal = StringIO.new
    assert_equal 1, Crawlscope::Cli.start([*arguments, "--no-link-map"], out: normal, err: StringIO.new)
    refute_includes normal.string, "Internal link map"
    assert summary.string.start_with?(normal.string)
  end

  def test_validate_describes_an_entry_root_missing_from_the_sitemap_without_fetching_it
    sitemap("/guide")
    html("/guide", "<main><a href='/'>Home</a></main>")

    output = StringIO.new
    arguments = ["validate", "--url", ORIGIN, "--sitemap", @sitemap, "--rules", "indexability"]
    assert_equal 0, Crawlscope::Cli.start(arguments, out: output, err: StringIO.new)
    assert_includes output.string, "Entry root HTML unavailable in this snapshot."
    assert_match(/Sitemap URLs reached\s+0 \/ 1/, output.string)
    assert_not_requested(:get, url("/"))
  end

  def test_invalid_cli_export_format_reports_an_option_error
    out = StringIO.new
    err = StringIO.new

    assert_equal 1, Crawlscope::Cli.start(%w[link-map --format svg], out: out, err: err)
    assert_empty out.string
    assert_includes err.string, "invalid argument: --format svg"
  end

  def test_rake_validation_suggests_rake_exports_with_the_same_sitemap
    sitemap("/", "/guide")
    html("/", '<a href="/guide">Guide</a>')
    html("/guide", "<h1>Guide</h1>")

    output, errors = capture_io do
      Crawlscope::RakeTasks.validate(url: ORIGIN, sitemap_path: @sitemap, rule_names: "indexability")
    end

    assert_empty errors
    args = "URL=#{ORIGIN} SITEMAP=#{@sitemap}"
    assert_includes output, "rake crawlscope:link_map #{args} > links.json"
    assert_includes output, "rake 'crawlscope:link_map[,,csv,nodes]' #{args} > nodes.csv"
    assert_includes output, "rake 'crawlscope:link_map[,,dot]' #{args} > links.dot"
    assert_includes output, "sfdp -Gsplines=line -Tsvg links.dot -o links.svg"
  end

  def test_dot_exports_all_nodes_and_pairs_above_the_previous_size_cutoff
    urls = Array.new(151) { |index| url("/page-#{index}") }
    nodes = urls.map { |url| {url: url} }
    pairs = urls.each_with_index.flat_map do |source, index|
      (1..4).map do |offset|
        {source_url: source, target_url: urls[(index + offset) % urls.size], occurrences: 1}
      end
    end
    output = StringIO.new

    Crawlscope::LinkMap::Report.new(nodes: nodes, pairs: pairs).write(output, format: :dot)

    assert_equal 151, output.string.lines.count { |line| line.include?("style=dashed") }
    assert_equal 604, output.string.lines.count { |line| line.include?(" -> ") }
  end

  def test_validation_snapshot_ignores_links_in_rendered_error_pages
    root = url("/")
    page = Crawlscope::Page.new(
      url: root, final_url: root, normalized_url: root, normalized_final_url: root,
      status: 404, headers: {"Content-Type" => "text/html"}, body: nil,
      doc: Nokogiri::HTML('<a href="/error-help">Help</a>')
    )

    report = Crawlscope::LinkMap::Audit.new(base_url: ORIGIN).from_pages(urls: [root], pages: [page]).to_h
    assert_nil report[:nodes].first[:click_depth]
    assert_empty report[:occurrences]
  end

  def test_remote_sitemap_children_stay_on_origin_and_robots_failure_is_closed
    remote_sitemap = url("/sitemap.xml")
    stub_request(:get, remote_sitemap).to_return(body: <<~XML)
      <sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
        <sitemap><loc>https://elsewhere.example/sitemap.xml</loc></sitemap>
        <sitemap><loc>/child.xml</loc></sitemap>
        <sitemap><loc>/unavailable.xml</loc></sitemap>
      </sitemapindex>
    XML
    stub_request(:get, url("/child.xml")).to_return(body: sitemap_xml("/", "https://elsewhere.example/external", "/private"))
    stub_request(:get, url("/unavailable.xml")).to_return(status: 503)
    stub_request(:get, url("/robots.txt")).to_return(status: 503)
    report = crawl(sitemap_path: remote_sitemap).to_h

    assert_equal "unavailable", report[:robots]
    assert_equal ["robots_unavailable"], report[:nodes].map { |node| node[:coverage] }.uniq
    assert_equal 1, report[:exclusions]["sitemap:outside_origin"]
    assert_equal 1, report[:exclusions]["sitemap:excluded_child"]
    assert_equal 1, report[:exclusions]["sitemap:unavailable_child"]
    assert_not_requested(:get, url("/"))
    assert_not_requested(:get, url("/private"))
    assert_not_requested(:get, "https://elsewhere.example/sitemap.xml")
  end

  private

  def sitemap(*paths)
    File.write(@sitemap, sitemap_xml(*paths))
  end

  def sitemap_xml(*paths)
    locations = paths.map { |path| "<url><loc>#{path.start_with?("/") ? url(path) : path}</loc></url>" }.join
    "<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">#{locations}</urlset>"
  end

  def url(path)
    "#{ORIGIN}#{path}"
  end

  def html(path, body)
    stub_request(:get, url(path)).to_return(body: body, headers: {"Content-Type" => "text/html; charset=utf-8"})
  end

  def crawl(**options)
    configuration = Crawlscope::Configuration.new
    configuration.fetch_executor = :threaded
    Crawlscope::Run.new(configuration: configuration).link_map(base_url: ORIGIN, sitemap_path: @sitemap, **options)
  end

  def cli(*arguments)
    arguments = ["--url", ORIGIN, "--sitemap", @sitemap, *arguments] unless arguments.first == "diff"
    out = StringIO.new
    err = StringIO.new
    status = Crawlscope::Cli.start(["link-map", *arguments], out: out, err: err)
    assert_equal 0, status, err.string
    assert_empty err.string
    out.string
  end
end
