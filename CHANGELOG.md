# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.13.2] - 2026-12-12


### Fixed

- recognize software source code



## [0.13.1] - 2026-12-09


### Added

- default language from active I18n locale




### Documentation

- reconcile locale and nofollow migration notes




### Fixed

- ignore nofollow links in redirect warnings



## [0.13.0] - 2026-12-03


### Added

- add reusable JSON-LD builders




### Changed

- separate validation from registry storage



### Upgrade instructions

- Update the dependency to 0.13.0 and run `bundle update crawlscope --conservative`.
- Replace generic host constructors with `Crawlscope::StructuredData::Builder`;
  keep domain facts and page classification in the host.
- Use `StructuredData::Serialization.json` for the exact CSP-registered script
  payload. Verify newly covered place and TechArticle markup using the
  independent validator. See the [0.13.0 upgrade guide](https://github.com/ethos-link/crawlscope/blob/v0.13.0/UPGRADE.md#0130).


## [0.12.1] - 2026-12-03


### Fixed

- validate common types and contextual dataset metadata



## [0.12.0] - 2026-12-02


### Added

- validate datasets and report warnings



## [0.11.2] - 2026-11-29


### Fixed

- follow pagination and consolidate link findings



## [0.11.1] - 2026-11-28


### Fixed

- skip missing-entry warnings for query URLs



## [0.11.0] - 2026-11-28


### Added

- add internal link maps and reachability reports



## [0.10.2] - 2026-11-15


### Added

- unify validation and reporting responsibilities

- enforce required structured data types by URL




### Fixed

- accept date-only review publication dates



## [0.10.1] - 2026-11-08


### Documentation

- make Ethos Link the canonical documentation home

- keep audited technical guidance alongside the code



## [0.10.0] - 2026-11-06


### Changed

- keep checks local and adopt Gemkit 0.3.1




### Fixed

- distinguish filtered URLs in crawl results



## [0.9.2] - 2026-11-05


### Changed

- keep shared verification policy in Gemkit

- adopt Gemkit 0.3.0




### Fixed

- preserve release lockfile checksums



## [0.9.1] - 2026-11-04


### Documentation

- adopt Gemkit 0.2 and shorten shared guidance



## [0.9.0] - 2026-11-04

### Changed

- Require Ruby 4.0 or newer.
- Use published Gemkit 0.1.0 for shared verification and release PRs, with workflow callers pinned to the same release commit.

### Added

- Support optional host-installed Rails 8 (`>= 8.0`, `< 9`), including explicit `crawlscope/rails` loading after the core.
- Reuse all packaged audit tasks in the repository, including indexability and content-quality checks.

### Removed

- Remove Railties as a runtime dependency so the Ruby library and CLI work without Rails.
- Replace local tagging and hook bypasses with reviewed release PRs published by GitHub Actions.

## [0.8.1] - 2026-10-06


### Fixed

- clarify findings and prevent redirect false positives



## [0.8.0] - 2026-07-24


### Added

- report Server-Timing metrics

- authenticate timing crawl requests




### Fixed

- use portable crawl configuration defaults



## [0.7.2] - 2026-07-23


### Fixed

- preserve host configuration



## [0.7.1] - 2026-07-21


### Added

- add lazy install generator



## [0.7.0] - 2026-07-21


### Added

- add commitlint and lefthook

- add lazy Rails task entrypoint



## [0.6.0] - 2026-06-01


### Added

- add bounded async crawl execution




### Changed

- default HTTP crawling to async

- update Ruby CI matrix




### Fixed

- respect noindex targets in sitemap link audit

- improve validation report readability



## [0.5.0] - 2026-05-31


### Added

- expand SEO audit checks



## [0.4.0] - 2026-05-21


### Added

- add indexability and content quality checks




### Fixed

- preserve release changelog history

- scope content ratio to main content

- harden indexability and uniqueness rules



## [0.3.0] - 2026-04-28


### Added

- add JobPost structured data




### Documentation

- fix missing changelog entry




### Fixed

- ldjson check now uses the same convention for default URL



## [0.2.0] - 2026-04-24


### Changed

- simplify crawl and structured data boundaries

- harden validation boundaries




### Fixed

- handle child sitemaps

- use URL for sitemap validation



## [0.1.0] - 2026-04-23


### Added

- add crawlkit release-ready audit gem

- add standalone validation commands

- move default schema rules into crawlkit




### Changed

- strengthen public API coverage

- load shared test dependencies

- rename crawlkit to crawlscope



