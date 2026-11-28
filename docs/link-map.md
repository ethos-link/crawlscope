# Internal link map

Use `link-map` to see where internal links appear, which pages have a verified
path from an entry root, and where observed links differ from your site's
manifest. The standalone command reads public HTML over HTTP and has its own
exit status. Validation prints a summary from the pages it already fetched.

## CLI

```bash
bundle exec crawlscope link-map --url https://www.example.com > before.json
bundle exec crawlscope link-map --url https://www.example.com \
  --inventory search-console.csv --manifest links.json --root / --root /guides/ \
  --view contextual --cluster onboarding --priority --format csv --table pairs
bundle exec crawlscope link-map --url https://www.example.com \
  --follow-limit 200 --follow-depth 3 --exclude-path /account > discovered.json
```

Supply the public site origin with `--url` or `URL`. The default sitemap is
`/sitemap.xml`. Use `--sitemap` or `SITEMAP` for a local file or a same-origin
sitemap URL. A local sitemap index reads child files from its own directory
tree. A remote index reads same-origin child URLs. Sitemap and robots requests
are crawl control files and can be outside the configured page path prefixes.
Use direct URLs for these files, since the command needs a response at the
specified sitemap URL and at `/robots.txt`.

Inventory accepts one URL per line or a UTF-8 CSV with a `URL`, `Page`,
`Pages`, or `Top pages` header. The inventory and manifest annotate the graph.
To fetch an inventory URL outside the sitemap, include it as an entry root or
enable link following and reach it through an observed link.

JSON contains nodes, individual link occurrences, unique directed
source–target pairs, expected edges, unrooted clusters, coverage exclusions,
and structured issues. Use `--format text` for a console summary with export
commands. CSV exports one table at a time. Choose `nodes`,
`occurrences`, `pairs`, `expected_edges`, or `issues`. Array and object fields use
JSON within their CSV cells. Spreadsheet formula prefixes are escaped in CSV.
A completed report returns status 0 even when it contains diagnostics or
partial coverage. Invalid configuration or an unreadable root sitemap returns 1.

## Rake and validation summary

```bash
bundle exec rake crawlscope:link_map URL=https://www.example.com > link-map.json
bundle exec rake 'crawlscope:link_map[https://www.example.com,sitemap.xml,csv,nodes]' > nodes.csv
bundle exec rake 'crawlscope:link_map[,,text]' URL=https://www.example.com
bundle exec rake crawlscope:validate URL=https://www.example.com
bundle exec crawlscope link-map --url https://www.example.com --format text
```

The export task also works with `bin/rails crawlscope:link_map` and uses the host
configuration. Validation prints a link map summary by default, including
reachability, missing coverage, unique link pairs, contextual inlink gaps,
and commands for exporting JSON, CSV, DOT, and rendering SVG with Graphviz.
Rake runs show Rake export commands. CLI runs show CLI export commands.
The summary reuses the sitemap pages already fetched by validation, including
browser-rendered HTML when enabled. If validation did not fetch the entry
root, the summary flags the missing coverage. Standalone exports use their
own public HTTP crawl and can start at the entry root even when it is absent
from the sitemap. Validation issues determine the exit status. Use
`--no-link-map` on the CLI or `LINK_MAP=0` with Rake to hide the section.

## Coverage and limits

- Every occurrence has its source, href with query and fragment removed,
  normalized target, anchor text, image alt text, recognized `rel` values, and
  position. A pair lists counts for all, contextual, and followable occurrences
  between the same URLs. Contextual means an anchor inside `main`, `article`, or a
  main landmark outside a navigation, footer, or sidebar landmark. Unmarked
  links have position `unknown` in the all-link view. Inbound source counts
  exclude links from a page to itself.
- Click depth is the fewest observed HTML link clicks from any entry root, with
  roots at depth 0. A verified same-origin redirect can connect to its final
  HTML response at the same depth. Link and page-level `nofollow` stay in the
  report and are excluded from traversal. A `noindex` HTML page can still be
  reachable. Indexability reflects the observed HTTP response, HTML, canonical,
  and noindex directives. Coverage marked `unobserved`, `fetch_failed`,
  `robots_disallowed`, `robots_unavailable`, or `page_limit` is partial evidence.
- `sitemap_reached` and `inventory_reached` record observed reachability for
  each membership. A sitemap-only node has neither an observed path from a
  root nor a recorded incoming link. Unreachable clusters group two or more
  fetched HTML pages connected to each other by followable links with no
  observed path from a root. A limit or failed fetch can hide paths. Sitemap
  membership and inventory membership cannot reveal links on pages the crawl
  did not fetch.
- Default requests cover the sitemap, the configured roots (default `/`), and
  allowed redirects from those URLs. A positive `--follow-limit` adds a
  breadth-first crawl of observed links from the entry roots. `--follow-depth`
  caps which newly linked pages are requested. The total cap on starting page
  requests is `--max-pages` (default 10,000), with up to five redirect hops per
  request. `--max-edges` caps retained occurrences (default 100,000). Pages
  are read in batches with a 5 MiB body limit. `outgoing_complete` is false
  when the occurrence cap cut short a page's extraction. The sitemap reader caps sitemap
  files at 100, distinct sitemap URLs at 100,000, and each sitemap body at 50
  MiB. Exclusions and per-node coverage show where these limits applied.
- Requests use the explicit origin and allowed path prefixes, including
  redirects. Supply repeated `--path` and `--exclude-path` flags to control the
  public area being audited. Query URLs are excluded from requests and pair
  counts. The export may retain a query-bearing occurrence with a sanitized
  href, no target, and `query` coverage. Credentials, headers, bodies, and
  cross-origin URL values are omitted from artifacts. Use a public origin
  and keep private data out of published paths, anchor text, and manifest
  labels, which are report fields.
- The command sends no authentication or profiling token. It reads
  `robots.txt` directives for `Crawlscope`, falling back to `*`. The
  longest matching Allow or Disallow rule wins, with Allow winning ties.
  HTTP 404 and 410 indicate an absent policy. Other failures, redirects, and
  invalid or oversized policies prevent page requests. [Robots Exclusion Protocol (RFC 9309)](https://www.rfc-editor.org/rfc/rfc9309.html)

## Intended links and a before/after comparison

Name priority pages and topic clusters in a host-app manifest, then add the
specific links you expect:

```json
{
  "pages": {
    "/guides/setup": {"priority": true, "page_type": "guide", "cluster": "onboarding"},
    "/guides/getting-started": {"page_type": "overview", "cluster": "onboarding"}
  },
  "edges": [
    {
      "source": "/guides/getting-started",
      "target": "/guides/setup",
      "type": "next_step",
      "position": "main",
      "reason": "Readers need the setup steps after choosing an installation method."
    }
  ]
}
```

A manifest edge matches its exact normalized source and target URLs, plus
`position` when supplied. `type` names the intended relationship for reviewers.
Include an `approved_exception` string to record the reason a missing edge is
acceptable. An expected link can be observed, missing, excepted, or unknown
when the source or edge coverage is incomplete.

Run the audit with the manifest and save a baseline:

```bash
bundle exec crawlscope link-map --url https://www.example.com --manifest links.json > before.json
```

If `/guides/setup` has
only a nav link and the report identifies the missing main-content link from
`/guides/getting-started`, add a descriptive link where that guide introduces
setup. Use the same roots, inputs, and crawl limits for the second snapshot:

```bash
bundle exec crawlscope link-map --url https://www.example.com --manifest links.json > after.json
bundle exec crawlscope link-map diff before.json after.json > changes.json
```

In the diff, look for the added pair or occurrence and an expected edge moving from
`missing` to `observed`. A smaller click depth is only expected when the new
link shortens the route. The measurements describe the audited HTML. Track
any impact on visitors and search performance separately.

Export DOT and use Graphviz's scalable layout to render the full graph:

```bash
bundle exec crawlscope link-map --url https://www.example.com --format dot > links.dot
sfdp -Gsplines=line -Tsvg links.dot -o links.svg
```

Boxes identify entry roots, dashed outlines identify URLs with no observed
click depth, and double borders identify priority pages. Edge labels give
occurrence counts. The `sfdp` engine uses straight edges to keep rendering
practical for dense graphs. To get a left-to-right diagram of a smaller graph,
filter by cluster or priority before rendering with
`dot -Tsvg links.dot -o links.svg`. These filters keep links touching the selected pages and keep the
neighboring nodes for context. Depth and inbound counts reflect the original
audit, even when a filter or contextual view hides links.

## Ruby and Rails

```ruby
require "crawlscope"
require "json"

report = Crawlscope::Run.new.link_map(
  base_url: "https://www.example.com",
  sitemap_path: "https://www.example.com/sitemap.xml",
  roots: ["/"],
  manifest: JSON.parse(File.read("links.json"))
)
report.to_h[:issues]
File.open("nodes.csv", "w") { |io| report.write(io, format: :csv, table: :nodes) }
```

In a Rails app with the installed initializer, apply it inside a task or
runner script before calling `Run#link_map`:

```ruby
CrawlscopeConfiguration.apply
report = Crawlscope::Run.new.link_map
File.open(Rails.root.join("tmp", "link-map.json"), "w") { |io| report.write(io) }
```

The run uses the configured base URL, sitemap, timeout, concurrency, and fetch
executor. You can pass audit options directly as keywords. See the Rails
integration guide for how to configure the initializer. [Rails integration](rails.md)
