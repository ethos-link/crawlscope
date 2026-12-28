# Upgrade Guide

Run `bundle exec rake verify` locally before pushing or preparing a release.
GitHub Actions runs commitlint and release packaging/publication only.

## Unreleased

### Optional PageSpeed audits

No changes are required for existing crawls. Run a [PageSpeed audit](README.md#pagespeed-and-core-web-vitals)
on a sitemap sample or explicit URLs. Lighthouse works without a key. Add a
Google API key through Rails credentials or the environment for CrUX field data.
Check the per-page coverage and errors before using the exit code for alerts.

### Structured-data language defaults

Structured-data builders now default to the active I18n locale when I18n is
loaded. Pass `language: nil` to retain omission or an explicit language to
override it. HowTo nodes use the same default as articles.

### Nofollow links are not followed redirects

`internal_link_redirects` now ignores links with `rel="nofollow"`. A redirect is
reported only when at least one followed internal link targets it, and the
listed sources are those followed links. Broken nofollow links still produce
`broken_internal_link`. Hosts that counted redirect warnings from intentionally
unfollowed links, such as sign-in redirects, should expect fewer warnings. No
configuration change is required.

## 0.13.0

### Shared structured data generation

Update the host's Crawlscope dependency to 0.13.0 and run
`bundle update crawlscope --conservative`. Require `crawlscope` at the
structured-data generation boundary (the builder does not load the HTTP,
HTML parsing or validation stack).

Replace application-local generic constructors with
`Crawlscope::StructuredData::Builder.new(base_url:, organization:, language:)`.
Pass actual application facts into its named constructors; retain domain
mapping, publication policy, licensing and pricing in the host. Use
`builder.node(type, **properties)` for additional types and
`builder.graph(*nodes)` for a shared JSON-LD context. Constructors return
string-keyed hashes. Snake-case symbol keys become Schema.org keys, nil
properties are omitted, and false and zero are preserved. Explicitly supply
dates, authors, ratings and other factual values.

Use `Crawlscope::StructuredData::Serialization.json(data)` for the script
payload. Register those exact bytes with the host's CSP implementation and
render the payload as raw script content. Do not HTML-escape it again.

Update audit expectations for newly validated TechArticle and place types.
Configure `required_structured_data_types` from actual host page semantics,
not crawler guesses. Retain stricter host-specific registry extensions, such
as dataset licensing. Verify rendered markup and both audit paths before
removing superseded helpers. See [the builder API](README.md#build-structured-data).

## 0.9.1

Development and release tooling uses Gemkit 0.3.1. Update the gem and workflow
pins together; see the [Gemkit upgrade guide](https://github.com/ethos-link/ethos-gemkit/blob/main/UPGRADE.md).
Runtime APIs are unchanged.

Use this file for host-app migration notes when a release changes public
contracts, required setup, component locals, generated assets, or runtime
behavior.

## 0.9.0

### Ruby 4 and optional Rails 8

Upgrade Ruby to 4.0 or newer before updating Crawlscope. Rails integrations now
require Rails 8 (`>= 8.0`, `< 9`). Upgrade the host Rails application when using
the generator or Railtie; plain Ruby and CLI callers do not need Rails.

Railties is no longer a runtime dependency. Rails applications must declare
Rails or Railties themselves. If Crawlscope loads before Rails, explicitly
require `crawlscope/rails` after the framework is available. Existing generated
initializers and `require "crawlscope/tasks"` loaders remain supported.

### Release preparation

Development uses published Gemkit 0.1.0. Install the bundle and hooks with
`bundle install` and `bundle exec lefthook install`.
Run `release:prepare` from current main to open a verified release PR; merging
that PR triggers workflow publication. Local preparation no longer tags, pushes
main or bypasses hooks. Configure Crawlscope's RubyGems publisher as documented
in the README; the shared workflow does not inherit another gem's permission.

## Next Release

### Structured-data warnings

Direct audit JSON reports now include `validation_warnings` beside
`validation_errors`. Update consumers with strict report schemas to accept
the new field. Ruby consumers can read `Entry#warnings`; warnings do not
change `Outcome#ok?`. Sitemap reports include two new advisory issue codes:
`structured_data_unsupported_type` and
`structured_data_missing_recommended_property`.

Custom registry implementations must implement `warnings(item)` alongside
`validate(item)`, or subclass `Crawlscope::SchemaRegistry`. Custom schemas can
declare a `recommended` list to enable missing-property warnings. Hosts with
their own Dataset schema can retain stricter licensing rules.

### Paginated link evidence

Set `config.pagination_parameters` or
`CRAWLSCOPE_PAGINATION_PARAMETERS` to the public query parameter names
used on links marked `rel="next"`. With the links rule enabled, opt-in
validation includes the additional fetches in `Result.pages`. Use
`Result.urls` for the sitemap inventory. The standalone link map includes
these links subject to its follow limits.

A broken sitemap URL now yields one `unexpected_status` issue with
`details[:source_urls]` when it also has broken incoming links. A page
with zero incoming links is reported once as an orphan.

### Validation console output

`crawlscope validate` and `crawlscope:validate` now show a link map summary
using the pages validation fetched. Exit codes are unchanged. If a script
expects the previous console output, pass `--no-link-map` to the CLI or set
`LINK_MAP=0` for Rake. Ruby callers can pass
`Crawlscope::Reporter.new(io: io, link_map: false)` to `Crawlscope::Run.new`.

### Review publication dates

Standalone and nested reviews now accept a date (`2026-09-16`) or timestamp for
`datePublished`, matching [Schema.org's Date or DateTime contract](https://schema.org/datePublished).
Invalid calendar dates still fail validation. Hosts no longer need to invent a
time to validate a review whose source publishes only its date.

### Required structured-data types

Set `config.required_structured_data_types` to a callback accepting a URL and
returning the types that page must contain. Separate strings require all types;
nested arrays accept alternatives, such as `[["Article", "BlogPosting",
"NewsArticle"]]`. The default remains no additional type requirements.
See [the rule configuration](docs/rules.md#required-types-by-url) for examples.

The default sitemap rule and direct URL audits apply the same requirements.
Custom rule registries must pass the callback through `required_types:` when
constructing their structured-data rule. Custom configuration objects supplied
to `Run` or `StructuredData::Check` can expose `required_structured_data_types`
to opt in. Existing objects without that optional setting retain their behavior.

### Shared audit outcomes and internal architecture

Direct structured-data audits now fail when an HTML page has no structured data
or contains a JSON-LD or microdata item missing `@type`. Detailed output,
summaries, and CLI/Rake exit status agree on these failures. Summary categories
also include failures on successful responses other than HTTP 200 and browser
responses without a status. Non-HTML responses remain successful skips.

Hosts using `validate_json_ld` or `crawlscope ldjson` must add the missing markup
or type to pass validation. Summary URL rows now retain the full URL, including
the host and query string; update text parsers that expected path-only rows.
The JSON report retains its existing shape and includes missing-type errors in
`validation_errors`.

JobPosting count checks are now opt-in and scoped to a host-supplied path
pattern. Crawlscope no longer assumes `/careers/...` identifies job detail
pages or that multiple JobPosting items are invalid on other pages. Hosts that
need exactly one JobPosting on job detail pages can replace the default rule:

```ruby
Crawlscope.configure do |config|
  config.rule_registry = -> {
    registry = Crawlscope::RuleRegistry.default(site_name: config.site_name)
    rules = registry.rules.map do |rule|
      if rule.code == :structured_data
        Crawlscope::Rules::StructuredData.new(job_posting_path: %r{/careers/[^/]+/?\z})
      else
        rule
      end
    end
    Crawlscope::RuleRegistry.new(rules: rules, default_codes: registry.default_codes)
  }
end
```

Use your application's actual job path pattern. The former
`Rules::StructuredData::CAREER_DETAIL_PATH` constant is removed; pass the pattern
directly when constructing the rule.

Existing `Crawl`, `Reporter`, rule entry points, issue fields, and
`StructuredData::Audit::Page` / `Outcome` constructors remain available.
Internal responsibilities now live under `Crawling`, `Documents`, `Reporting`,
and `Rules::Links`; see [architecture](docs/architecture.md) for extension points.

### Images missing alt attributes

The default `content_quality` rule now emits one `missing_image_alt` warning per
HTML page containing `<img>` elements without an `alt` attribute. Empty
`alt=""` attributes remain valid for decorative images. Details include `count`
and `image_sources`; text reports list the affected image sources.

No host configuration changes are required. Applications that count warnings or
fail crawls on warnings should expect this additional check. Add appropriate alt
text to informative images or `alt=""` to decorative images to resolve warnings.

### Query links retain their own URL identity

URL normalization now preserves query strings and still removes fragments.
Resolvers, caches and issue consumers must keep the query string when identifying
a URL. A filtered page no longer shares a resolution or inbound-link count with
its unfiltered page.

Nofollow warnings exclude self-links and destinations that explicitly declare
`noindex` in their response headers or HTML. Other indexable destinations,
including query URLs, still produce nofollow warnings. Broken and redirected
links remain checked. No host configuration changes are required.

The `indexable_page_missing_from_sitemap` warning now applies only to resolved
destinations without a query string. Keep the URLs you intend to index in the
sitemap and update any warning-count baselines that included query variants.
Existing sitemap entries with query strings still receive sitemap validation.

### Structured-data length errors include the measured size

String-length schema errors now include an optional `length` field with the
actual character count. Text reports show the measurement and limit, such as
`Article.headline: 125 characters; maximum 110`. Existing `field`, `issue`, and
`type` fields remain available, and `issue` retains the original validator
message. Applications that enforce exact error-object keys must accept `length`.

### One warning per redirect or canonical mismatch

Sitemap redirects now emit only `sitemap_redirect_url`, rather than also emitting
`redirected_page`. Applications that match `redirected_page` must switch to
`sitemap_redirect_url`; `final_url` and final HTTP `status` remain in details.

Metadata and canonical-target checks skip redirect aliases, so the destination's
canonical is not compared with the redirect's original URL. Metadata checks still
run when the destination is itself in the crawl.

A directly served page with a different canonical emits one warning:
`non_canonical_page_in_sitemap` when it is in the sitemap, or `canonical_mismatch`
otherwise. Applications that previously counted both warnings should handle
either code as one mismatch.

Metadata length reports put the field and limit in the group heading; rows show
only the measured length. Server timing's page list now includes only durations
strictly greater than 50 ms. Aggregate timing statistics still include all
responses, and `result.server_timing_summary` retains all timing data.

### Redirect URLs are excluded from uniqueness checks

Uniqueness checks now compare only HTML pages whose normalized requested and
final URLs match. Redirect aliases no longer produce duplicate-title,
duplicate-description, duplicate-text, or similar-text warnings from the
destination's content. Redirect issues remain in the crawl report. Separate
pages that serve identical content without a redirect are still checked.

No host-app configuration changes are required. Applications that count
uniqueness issues should expect fewer warnings when sitemap URLs redirect.

### Clearer audit messages

Text reports now use plain-language group headings with severity counts and
show errors before warnings and notices. The repeated category summary is
removed. Structured-data errors show the type, field, and constraint on separate
lines (for example, `Article.headline: 125 characters; maximum 110`). Sitemap
redirects show the destination and its final HTTP status once, without the host
for same-origin URLs.
Canonical warnings now identify the canonical target and explain the mismatch.
Link warnings use `linked from` and `links to` to identify each URL's role.
Length and ratio warnings include the limit and units. Reports show every issue
and every related URL on separate lines. Duplicate-title and description values
are shown in full. Link rules retain all source and target URLs rather than
three samples. Missing-sitemap issues keep `source_url` and also provide
`source_urls` with all pages that link to the missing URL. Server timing retains
full descriptions and lists every page whose duration exceeds 50 ms.

Host applications that parse report text or issue messages must update their
matching patterns. Prefer issue codes and structured `details` for automation;
these retain their existing fields, including the original schema errors,
redirect status and final URL, and canonical href. No configuration changes are
required.

The former report limits `Reporter::MAX_ISSUES_PER_GROUP` and
`Rules::Links::MAX_SOURCES_IN_ERROR` are removed. Host applications that reference
these constants must remove those references.

### Default sitemap is fetched over HTTP

Crawlscope no longer prefers `public/sitemap.xml` when validating a localhost
application. Without an explicit `SITEMAP` or configured `sitemap_path`, it now
fetches `/sitemap.xml` from the configured base URL so the crawl observes the
live application and database state.

The Rails installer now generates the same HTTP default. Regenerate or update
existing initializers that use `Rails.public_path.join("sitemap.xml")`.
Explicit local sitemap paths remain supported through `SITEMAP`, `--sitemap`,
or `config.sitemap_path`.

`CRAWLSCOPE_PROFILE_TOKEN` is now the portable default for standalone CLI, Rake,
Rails, and plain Ruby usage. Explicit `config.profile_token` values still take
precedence.

### Server-Timing report output

No host configuration is required. When one or more responses publish a
`Server-Timing` header, the text report now includes an optional `Server Timing`
section. Host applications that parse report text should accept this additional
section.

Parsed metrics are available through `page.server_timing`, and aggregate data is
available through `result.server_timing_summary`. Crawlscope interprets `dur`
values as milliseconds and ignores malformed entries while reporting their
count.

### Ruby 3.3 is now required

Crawlscope now depends on the current Async runtime for production async HTTP
fetching. Host applications must run Ruby 3.3 or newer before upgrading.

Recommended migration:

1. Upgrade the host application runtime to Ruby 3.3 or newer.
2. Run `bundle update crawlscope async async-http async-http-faraday`.
3. Crawlscope now uses `FETCH_EXECUTOR=async` by default for HTTP crawling.
4. Set `FETCH_EXECUTOR=threaded` or pass `--fetch-executor threaded` for a
   conservative rollout or for explicit thread-pool execution.
5. Browser rendering continues to use threaded execution by default because
   async fetch execution is only supported with HTTP rendering.
