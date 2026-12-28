# Crawlscope

[![Gem Version](https://badge.fury.io/rb/crawlscope.svg)](https://badge.fury.io/rb/crawlscope)
[![Commit messages](https://github.com/ethos-link/crawlscope/actions/workflows/commitlint.yml/badge.svg)](https://github.com/ethos-link/crawlscope/actions/workflows/commitlint.yml)

`crawlscope` audits sitemap URLs for indexability, metadata, structured data and internal links.

It is built by [Ethos Link](https://www.ethos-link.com) and used in production by [Reviato](https://www.reviato.com).

It is designed for Rails apps and plain Ruby scripts that want:

- sitemap-driven crawling
- structured validation issues instead of free-form strings
- app-configurable rule and schema registries
- first-party rake tasks instead of a large DSL
- optional browser rendering for JavaScript-heavy pages

It works in three modes:

- as a plain Ruby library
- as a standalone CLI
- as Rails rake tasks through the included Railtie

The default rule set includes:

- indexability blockers
- metadata validation
- structured-data validation
- uniqueness checks
- content-quality checks
- internal-link checks

## PageSpeed and Core Web Vitals

Run `pagespeed` only for public pages you intend to share with Google.
Ordinary crawls never call Google. Without a key, this command requests a
[PageSpeed Insights](https://developers.google.com/speed/docs/insights/v5/get-started)
Lighthouse score for each selected URL. With a key, it also requests field
measurements from the [Chrome UX Report](https://developer.chrome.com/docs/crux/api/).
Enable both APIs in one Google Cloud project and restrict the key to those APIs.
Set `CRAWLSCOPE_GOOGLE_API_KEY` or use [Rails credentials](docs/rails.md#pagespeed).
Each API has its own quota. Requests run sequentially.

By default, the audit uses the configured sitemap or `/sitemap.xml` on the
configured public origin. It follows same-origin sitemap indexes, removes
duplicates and selects up to five URLs at evenly spaced positions in the
sorted list. The report includes the eligible count and exclusions. Use
`--max-pages` to change the sample size or repeat `--url` to measure an exact
list without sampling. Explicit URLs cannot contain credentials, queries or
fragments. The audit never forwards the crawl profile token.

```sh
bundle exec crawlscope pagespeed --sitemap https://example.com/sitemap.xml
bundle exec crawlscope pagespeed --base-url https://example.com --sitemap ./sitemap.xml --max-pages 10
bundle exec crawlscope pagespeed --url https://example.com/ --url https://example.com/pricing --strategy desktop
bin/rails crawlscope:pagespeed
```

```ruby
report = Crawlscope::PageSpeed.new(strategy: "mobile").call(base_url: "https://example.com", max_pages: 10)
puts JSON.generate(report.to_h)
exit 1 unless report.ok?
```

The Ruby constructor accepts `api_key:` and defaults to mobile. Pass
`api_key: nil` for Lighthouse alone. Use `call(urls: [...])` for explicit URLs.
Read each page's `lab_score` on a 0–1 scale. Under `field`, each available
metric has a 75th percentile (`p75`) and a [rating](https://web.dev/articles/defining-core-web-vitals-thresholds).
LCP and INP use milliseconds. CLS is unitless. Without a key, field coverage is `disabled`.
With a key, coverage is `complete`,
`partial`, `unavailable` or `error`. A CrUX page with too few observations
can have no field data even when Lighthouse returns a score.

The CLI and Rake task emit JSON and exit unsuccessfully for a poor field
metric, a provider error or an unavailable sitemap child. They retain successful results for other pages
and sources. Missing observations alone leave the exit status successful.
Check coverage separately when field measurements are required. Use canonical
URLs. A different final page, origin fallback or device mismatch is an error.
Schedule runs and retain reports in the calling application or monitoring system.

## Internal link map

Run `crawlscope link-map --url https://example.com` to export a sitemap-based
internal link graph, inspect observed click depth, and compare expected links.
The command also supports CSV, DOT, and before/after snapshots. See the
[link map guide](docs/link-map.md) for CLI, Ruby, and Rails examples.

## Documentation

This README and the linked repository guides describe the checked-out code.
The [Ethos Link project page](https://www.ethos-link.com/opensource/crawlscope)
provides the canonical public project guide, overview and resources.

- [Rails integration and tasks](docs/rails.md)
- [Rule catalogue and schema registries](docs/rules.md)
- [Server timing and diagnostic headers](docs/server-timing.md)

## Installation

Crawlscope requires Ruby 4.0 or newer. Rails is optional; the CLI and Ruby
library run without it. Rails integration requires host-installed Rails 8.

Add this line to your application's Gemfile:

```ruby
gem "crawlscope", require: false
```

`require: false` keeps Crawlscope and its crawl stack out of normal Rails web
and job process boot. Require `crawlscope` at the application boundary that
runs an audit, or use the task setup below.

And then execute:

```bash
bundle install
```

Or install it directly:

```bash
gem install crawlscope
```

If you want browser rendering, also add:

```ruby
gem "ferrum"
```

`crawlscope` only loads Ferrum when you run in browser mode. Install a compatible Chrome or Chromium executable as well.

## Build structured data

Use the builder to express application-owned facts as Schema.org JSON-LD.
It does not fetch pages, run a validation audit, or depend on Rails.

```ruby
require "crawlscope"

schema = Crawlscope::StructuredData::Builder.new(
  base_url: "https://example.com",
  organization: {name: "Example", logo: "https://example.com/logo.png"},
  language: "en"
)

article = schema.article(
  headline: "A guide",
  date_published: Date.new(2026, 1, 2),
  main_entity_of_page: "https://example.com/guide",
  author: schema.person(name: "Jane Smith")
)
breadcrumbs = schema.breadcrumb([
  {name: "Home", item: "https://example.com"},
  {name: "A guide", item: "https://example.com/guide"}
])
payload = Crawlscope::StructuredData::Serialization.json(
  schema.graph(article, breadcrumbs)
)
```

If I18n is loaded, omitted `language:` defaults to the active locale when the
builder is constructed. Pass an explicit language to override it or `nil` to
omit language metadata. Standalone apps do not need I18n.

Constructors return ordinary hashes with string Schema.org keys. Snake-case
symbol keys become lower camel case, and `:id` becomes `"@id"`; literal string
keys are preserved. Dates and times become ISO 8601 strings. Nil hash values
are omitted; zero and false remain. Nested nodes and graphs inherit the
standard context. Other properties can be supplied explicitly as keywords.

- Identity: `organization`, `person`, `website`.
- Navigation: `webpage`, `collection_page`, `item_list(items)`, `breadcrumb(items)`.
- Editorial: `article`, `faq(items)` (question/answer pairs), `how_to(name:, steps:)`.
- Commercial: `software_application`, `web_application`, `product`, `offer`.
- Places: `local_business(name:, type:)`, `postal_address`, `geo_coordinates`,
  `opening_hours`.
- Research: `dataset`, `data_catalog`, `data_download`.
- Extension: `node(type, **properties)` for other Schema.org types.

The builder numbers breadcrumb, list and instruction entries from one. The
configured organization becomes the default publisher for articles and
applications; the configured language applies to articles, web pages, websites
and datasets. Override these defaults per call, including with nil to omit them.
The base URL is the default organization and website URL; other URLs must come
from the host. Publish only accurate facts that correspond to the page. The
builder does not infer ratings, dates, price, license, author or place category.

`Serialization.json` returns a JSON string escaped for a script element;
it is not marked HTML-safe. Rails applications can insert the payload as raw
content in a JSON-LD script after registering it with their own CSP policy.
Keep nonce, script hashes and HTML rendering in the host. Use the same
`SchemaRegistry` or the independent HTML validator in tests. Constructors do
not automatically validate; unsupported types remain available through
`node` and can be registered for validation.

## CLI Usage

Validate a site from its default sitemap:

```bash
crawlscope validate --url https://example.com
```

Validate only specific rules:

```bash
crawlscope validate --url https://example.com --rules metadata,links
```

Validate structured data on one or more URLs:

```bash
crawlscope ldjson --url https://example.com/article
crawlscope ldjson --url https://example.com/a --url https://example.com/b --summary
```

To use a non-default sitemap, pass `--sitemap`:

```bash
crawlscope validate --url https://example.com --sitemap https://example.com/sitemap.xml
```

Child sitemap indexes are supported automatically.

Set `CRAWLSCOPE_PROFILE_TOKEN` through the process environment or your secret
manager when the site protects diagnostic timing with `X-Profile-Token`.
Crawlscope intentionally has no `--profile-token` flag because command arguments
can be exposed through shell history and process listings.

Validation output is grouped for terminal scanning:

```text
Crawlscope validation
Base URL: https://example.com
Sitemap: https://example.com/sitemap.xml
URLs: 24
Pages: 24
Status: WARNINGS
Issues: 3 total (3 warnings)

Links: Too few incoming links without nofollow (2 warnings)
  - /pricing  incoming links without nofollow: 1; minimum 2
      linked from: /
  - /features  incoming links without nofollow: 1; minimum 2
      linked from: /

Metadata: Missing title (1 warning)
  - /draft  missing <title>
```

Reports include all issues and related URLs. Errors appear before warnings and
notices. Each related URL has a label, such as `linked from`, `links to`, or
`page`. JSON-LD errors appear below the page URL with the type, field, and
constraint. Same-origin URLs use paths; other URLs retain their scheme and host.
For automation in Ruby, use `result.issues` and each issue's `code`, `severity`,
`url`, and `details` rather than matching the report text.

Metadata length limits appear in the group heading; each row shows the measured
length. The default maximums are 160 characters for a meta description and 110
characters for an Article JSON-LD `headline`. These are separate Crawlscope
validation limits for separate fields. Server timing lists pages only when the
reported duration exceeds 50 ms; aggregate statistics include all responses.

For a directory that uses query parameters on pagination links, set
`CRAWLSCOPE_PAGINATION_PARAMETERS` to a comma-separated list of public
parameter names, such as `page` or `after`. Validation follows same-path,
same-origin query links marked with `rel="next"` when the links rule is
enabled. These pages supply link evidence and count toward fetched pages.
Validation caps this traversal at 2,500 additional pages. The standalone link
map also respects its follow-depth and page limits. Allowlisted query values
can appear in the output, so only enable parameters with public values.

Set `CRAWLSCOPE_DESCRIPTION_MIN_LENGTH` or `CRAWLSCOPE_MIN_VISIBLE_WORDS`
to set the corresponding minimum. A value of zero disables that length
warning. The metadata rule still reports missing descriptions.

## Ruby Usage

```ruby
require "crawlscope"

crawl = Crawlscope::Crawl.new(
  base_url: "https://example.com",
  sitemap_path: "https://example.com/sitemap.xml",
  rules: Crawlscope::RuleRegistry.default(site_name: "Example").rules,
  schema_registry: Crawlscope::SchemaRegistry.default
)

result = crawl.call

puts result.ok?
puts result.issues.to_a.map(&:message)
```

## Result Shape

`Crawlscope::Crawl` returns a `Crawlscope::Result` with:

- `urls`: sitemap URLs selected for validation
- `pages`: fetched page snapshots
- `issues`: structured issues with `code`, `severity`, `category`, `url`, and `message`
- `server_timing_summary`: aggregate response timing data when pages publish it

`result.ok?` returns `false` when an error is present. Warnings and notices
remain available through `result.issues` without making the result fail.

## Rails integration

Add `gem "crawlscope", require: false` to the host application's Gemfile, run
`bundle install`, then install the task/configuration integration:

```sh
bin/rails generate crawlscope:install
bin/rails crawlscope:validate
```

Edit the generated `Crawlscope.configure` block to set `base_url`,
`sitemap_path` and any custom rule/schema registries. Tasks load and apply it
automatically. From runtime application code, apply the generated loader and
execute the crawl explicitly:

```ruby
CrawlscopeConfiguration.apply
result = Crawlscope.configuration.audit.call
```

See [Rails integration](docs/rails.md) for lazy loading, all tasks,
environment overrides and structured-data URL audits.

## Configuration and limits

The shared configuration defaults to HTTP rendering, the async fetch executor,
10 concurrent requests and a 20-second request timeout. Browser rendering uses
the threaded executor with at most four concurrent browser fetches. Configure
`concurrency`, `timeout_seconds`, `renderer`, `fetch_executor`, `rule_registry`
and `schema_registry` through `Crawlscope.configure` when using that shared
configuration; direct `Crawlscope::Crawl.new` callers pass their own options.

Use [rule and schema registries](docs/rules.md) to select or extend checks.
Near-duplicate scanning is limited to 250 HTML pages by default; exact duplicate
checks still run for larger crawls. Validation describes observed responses and
configured rules; it does not establish Google rich-result eligibility or
search ranking.

[Server timing](docs/server-timing.md) covers response timings, diagnostic
profile tokens and the limits of those measurements.

## Contributing

1. Fork it
1. Create a branch (`git checkout -b feature/my-feature`)
1. Commit your changes
1. Push (`git push origin feature/my-feature`)
1. Open a Pull Request

Please use [Conventional Commits](https://www.conventionalcommits.org/) for commit messages.

## License

MIT License, see [LICENSE.txt](LICENSE.txt)

## Development and releases

Use published [Ethos Gemkit](https://github.com/ethos-link/ethos-gemkit) for shared
tooling. Keep the exact Gemfile version and workflow commit pins on the same release.

```sh
bundle install
bundle exec lefthook install
bundle exec rake verify
```

Tests use controlled local fixtures and need no service account.
Release preparation, publication, registry setup and recovery are documented
in the [Gemkit release guide](https://github.com/ethos-link/ethos-gemkit#releasing-a-gem).

## About Ethos Link

[Ethos Link](https://www.ethos-link.com) is a software company founded by
[Paulo Fidalgo](https://www.fidalgo.pt). This gem is part of the open-source
tooling we publish alongside our business products:

- [Reviato](https://www.reviato.com): collect private customer feedback and analyse public reviews.
- [Nuntio](https://www.nuntiohq.com): prepare, review and schedule social posts.
- [EthosPlaces](https://www.ethos.place): find places, opening hours and contact details.

Explore our [open-source projects](https://www.ethos-link.com/opensource).
