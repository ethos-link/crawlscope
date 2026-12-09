# frozen_string_literal: true

require "test_helper"
require "i18n"

class CrawlscopeStructuredDataBuilderTest < Minitest::Test
  Builder = Crawlscope::StructuredData::Builder
  Serialization = Crawlscope::StructuredData::Serialization

  def test_configured_identity_defaults_are_local_and_overridable
    builder = Builder.new(base_url: "https://example.com", organization: {name: "Example", logo: "https://example.com/logo.png"}, language: "en")
    article = builder.article(headline: "Guide", date_published: Date.new(2026, 1, 2), description: nil)

    assert_equal({
      "@context" => "https://schema.org",
      "@type" => "Article",
      "headline" => "Guide",
      "datePublished" => "2026-01-02",
      "inLanguage" => "en",
      "publisher" => {"@type" => "Organization", "name" => "Example", "url" => "https://example.com",
                      "logo" => {"@type" => "ImageObject", "url" => "https://example.com/logo.png"}}
    }, article)
    assert_empty Crawlscope::SchemaRegistry.default.validate(article)
    assert_equal "fr", builder.article(headline: "Guide", in_language: "fr")["inLanguage"]
    refute builder.article(headline: "Guide", publisher: nil).key?("publisher")
    refute Builder.new.article(headline: "Guide").key?("publisher")
    refute builder.organization(logo: nil).key?("logo")
    assert_equal "https://example.com/logo.png", builder.organization.fetch("logo").fetch("url")
    article.fetch("publisher").fetch("name").replace("Other")
    assert_equal "Example", builder.organization.fetch("name")
  end

  def test_language_defaults_to_the_active_locale_but_can_be_overridden_or_omitted
    previous = I18n.available_locales
    I18n.available_locales = %i[en es]
    builder = I18n.with_locale(:es) { Builder.new }

    assert_equal "es", builder.article(headline: "Guide")["inLanguage"]
    assert_equal "es", builder.how_to(name: "Guide", steps: [{name: "Start", text: "Begin"}])["inLanguage"]
    assert_equal "en", Builder.new(language: "en").website(name: "Site")["inLanguage"]
    refute Builder.new(language: nil).webpage(name: "Page", url: "https://example.com").key?("inLanguage")
  ensure
    I18n.available_locales = previous
  end

  def test_graph_uses_one_context_and_independently_validates
    builder = Builder.new
    breadcrumb = builder.breadcrumb([{name: "Home", item: "https://example.com"}, {name: "Guide", item: "https://example.com/guide"}])
    faq = builder.faq([{"question" => "Why?", "answer" => "Because."}])
    graph = builder.graph(breadcrumb, faq)

    assert_equal [1, 2], graph.fetch("@graph").first.fetch("itemListElement").map { |item| item.fetch("position") }
    assert_equal({"@type" => "Question", "name" => "Why?", "acceptedAnswer" => {"@type" => "Answer", "text" => "Because."}}, faq.fetch("mainEntity").first)
    assert graph.fetch("@graph").none? { |entry| entry.key?("@context") }
    assert_equal "https://schema.org", faq.fetch("@context")
    assert_empty validator.call(html: script(graph), required_types: %w[BreadcrumbList FAQPage]).findings
  end

  def test_generates_commercial_and_navigation_nodes_without_inventing_facts
    builder = Builder.new
    offer = builder.offer(price: 0, price_currency: "USD", availability: "https://schema.org/InStock")
    software = builder.software_application(name: "Example", offers: offer)

    assert_equal 0, software.dig("offers", "price")
    refute software.key?("aggregateRating")
    assert_empty Crawlscope::SchemaRegistry.default.validate(software)
    assert_equal false, builder.dataset(name: "Research", description: "Public data", is_accessible_for_free: false)["isAccessibleForFree"]
    refute builder.dataset(name: "Research", description: "Public data").key?("license")
    assert_equal "WebApplication", builder.web_application(name: "Tool")["@type"]
    assert_equal "Product", builder.product(name: "Product")["@type"]
    assert_equal "Person", builder.person(name: "Author")["@type"]
    assert_equal "WebSite", builder.website(name: "Site")["@type"]
    assert_equal "CollectionPage", builder.collection_page(name: "Guides", url: "https://example.com/guides")["@type"]
    assert_equal 1, builder.item_list([{name: "Guide"}]).dig("itemListElement", 0, "position")
    assert_equal 1, builder.how_to(name: "Guide", steps: [{name: "Step", text: "Do it"}]).dig("step", 0, "position")
    assert_equal "DataCatalog", builder.data_catalog(name: "Research")["@type"]
    assert_equal "https://example.com/data.csv", builder.data_download(content_url: "https://example.com/data.csv")["contentUrl"]
  end

  def test_place_constructor_respects_host_type_and_facts
    builder = Builder.new
    place = builder.local_business(type: "Restaurant", name: "Cafe",
      address: builder.postal_address(street_address: "Main Street", address_region: "CA"),
      geo: builder.geo_coordinates(latitude: 0, longitude: 1.5),
      opening_hours_specification: [builder.opening_hours(day_of_week: "Monday", opens: "09:00", closes: "17:00")])

    assert_equal "Restaurant", place["@type"]
    assert_equal "CA", place.dig("address", "addressRegion")
    refute place.fetch("address").key?("@context")
    assert_equal 0, place.dig("geo", "latitude")
    assert_equal "09:00", place.dig("openingHoursSpecification", 0, "opens")
    assert_empty validator.call(html: script(place), required_types: ["Restaurant"]).findings
    place.fetch("geo").delete("latitude")
    assert_includes validator.call(html: script(place)).findings.map(&:code), :structured_data_schema_error
  end

  def test_validator_rejects_invalid_nodes_even_inside_untyped_graph
    graph = {"@context" => "https://schema.org", "@graph" => [
      {"@type" => "FAQPage", "mainEntity" => []},
      {"name" => "Untyped"}
    ]}
    result = validator.call(html: script(graph))
    assert_equal [:structured_data_missing_type, :structured_data_schema_error], result.findings.map(&:code)
    assert_equal ["$.@graph[1]"], result.findings.first.paths
  end

  def test_empty_or_non_object_graph_cannot_pass_type_validation
    [[], [1]].each do |nodes|
      result = validator.call(html: script({"@context" => "https://schema.org", "@graph" => nodes}))
      assert_includes result.findings.map(&:code), :structured_data_missing_type
    end
  end

  def test_technical_articles_are_validated
    registry = Crawlscope::SchemaRegistry.default
    article = Builder.new.article(type: "TechArticle", headline: "Help", date_modified: Date.new(2026, 1, 1))
    assert_empty registry.validate(article)
    assert_empty registry.warnings(article)
    refute_empty registry.validate(article.except("headline"))
  end

  def test_serialization_preserves_data_without_terminating_script
    data = Builder.new.person(name: "</script><p>&\u2028\u2029</p>")
    payload = Serialization.json(data)

    refute_match(/[<>&\u2028\u2029]/, payload)
    assert_equal data, JSON.parse(payload)
    assert_equal data, Crawlscope::StructuredData::Document.new(html: script(data)).json_ld_items.first
  end

  def test_generic_node_accepts_explicit_schema_keys_and_does_not_mutate_input
    fields = {:id => "https://example.com/#id", "sameAs" => ["https://example.org"], :date_modified => Time.utc(2026, 2, 1)}
    data = Builder.new.node("CustomType", **fields)
    assert_equal "https://example.com/#id", data["@id"]
    assert_equal ["https://example.org"], data["sameAs"]
    assert_equal "2026-02-01T00:00:00Z", data["dateModified"]
    assert_instance_of Time, fields.fetch(:date_modified)
  end

  private

  def script(data)
    %(<script type="application/ld+json">#{Serialization.json(data)}</script>)
  end

  def validator
    Crawlscope::StructuredData::Validator.new(schema_registry: Crawlscope::SchemaRegistry.default)
  end
end
