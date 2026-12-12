# frozen_string_literal: true

require "test_helper"

class CrawlscopeSchemaRegistryTest < Minitest::Test
  def test_review_publication_accepts_dates_and_timestamps
    ["2026-09-16", "2026-09-16T12:30:00Z"].each do |published|
      review = {"@type" => "Review", "datePublished" => published, "reviewRating" => {"@type" => "Rating", "ratingValue" => 5}}
      items = [review.merge("itemReviewed" => {"@type" => "SoftwareApplication", "name" => "Example"})]
      items.concat(%w[SoftwareApplication WebApplication Product].map { |type| {"@type" => type, "name" => "Example", "review" => review} })

      items.each do |item|
        assert_empty Crawlscope::SchemaRegistry.default.validate(item), item.inspect
      end
    end
  end

  def test_review_publication_rejects_invalid_calendar_dates
    ["2026-02-30", "2026-13-01", "not a date"].each do |published|
      review = {"@type" => "Review", "datePublished" => published, "reviewRating" => {"@type" => "Rating", "ratingValue" => 5}}
      [review.merge("itemReviewed" => {"@type" => "SoftwareApplication"}),
        {"@type" => "SoftwareApplication", "name" => "Example", "review" => review}].each do |item|
        assert Crawlscope::SchemaRegistry.default.validate(item).any? { |error| error.fetch(:field).end_with?("datePublished") }, item.inspect
      end
    end
  end

  def test_registers_and_fetches_schema_by_type
    registry = Crawlscope::SchemaRegistry.default
    schema = {"type" => "object"}

    registry.register("Article", schema)

    assert registry.registered?("Article")
    assert_equal schema, registry.fetch("Article")
  end

  def test_dup_copies_registered_schemas
    registry = Crawlscope::SchemaRegistry.new(schemas: {"ThingOne" => {"type" => "object"}})

    copy = registry.dup
    copy.register("ThingTwo", {"type" => "object"})

    assert registry.registered?("ThingOne")
    refute registry.registered?("ThingTwo")
    assert copy.registered?("ThingTwo")
  end

  def test_validate_reports_default_schema_errors
    errors = Crawlscope::SchemaRegistry.default.validate(
      {
        "@context" => "https://schema.org",
        "@type" => "Article"
      }
    )

    assert_predicate errors, :any?
    assert_equal "Article", errors.first[:type]
    assert_includes errors.first[:issue], "headline"
  end

  def test_default_registry_includes_extended_schema_types
    registry = Crawlscope::SchemaRegistry.default

    assert registry.registered?("HowTo")
    assert registry.registered?("Recipe")
    assert registry.registered?("Event")
    assert registry.registered?("VideoObject")
  end

  def test_length_errors_include_character_count_without_copying_the_value
    error = Crawlscope::SchemaRegistry.default.validate({"@type" => "Article", "headline" => "é" * 111}).first

    assert_equal 111, error[:length]
    assert_equal "headline", error[:field]
    assert_includes error[:issue], "maximum string length of 110"
    assert_equal [:field, :issue, :type, :length], error.keys
  end

  def test_measures_string_fields_inside_nested_arrays
    schema = {
      type: "object",
      properties: {
        entries: {type: "array", items: {type: "object", properties: {name: {type: "string", maxLength: 3}}}}
      }
    }
    registry = Crawlscope::SchemaRegistry.new(schemas: {"Thing" => schema})
    errors = registry.validate({"@type" => "Thing", "entries" => [{"name" => "ok"}, {"name" => "éééé"}]})

    assert_equal 1, errors.size
    assert_equal "entries/1/name", errors.first[:field]
    assert_equal 4, errors.first[:length]
  end

  def test_measures_each_graph_items_headline_independently
    errors = Crawlscope::SchemaRegistry.default.validate({"@graph" => [
      {"@type" => "Article", "headline" => "a" * 111},
      {"@type" => "Article", "headline" => "b" * 125}
    ]})

    assert_equal [111, 125], errors.map { |error| error[:length] }
  end

  def test_web_application_review_requires_review_rating
    errors = Crawlscope::SchemaRegistry.default.validate(
      {
        "@context" => "https://schema.org",
        "@type" => "WebApplication",
        "name" => "ROI Calculator",
        "url" => "https://example.com/tools/uplift",
        "review" => {
          "@type" => "Review",
          "reviewBody" => "Helpful tool."
        }
      }
    )

    assert errors.any? { |error| error[:issue].include?("did not contain a required property of 'reviewRating'") }
  end

  def test_product_allows_image_object_variants
    errors = Crawlscope::SchemaRegistry.default.validate(
      {
        "@context" => "https://schema.org",
        "@type" => "Product",
        "name" => "Example Product",
        "image" => {
          "@type" => "ImageObject",
          "url" => "https://example.com/image.png"
        }
      }
    )

    assert_empty errors
  end

  def test_rule_registry_raises_for_unknown_rules
    error = assert_raises(Crawlscope::ConfigurationError) do
      Crawlscope::RuleRegistry.default.rules_for("metadata,unknown")
    end

    assert_equal "Unknown Crawlscope rules: unknown", error.message
  end

  def test_common_schema_types_validate_properties_without_unsupported_warnings
    registry = Crawlscope::SchemaRegistry.default
    [
      [{"@type" => "Person", "name" => "Example", "sameAs" => ["https://example.com/author"]}, "name"],
      [{"@type" => "CollectionPage", "name" => "Guides", "url" => "https://example.com/guides"}, "url"],
      [{"@type" => "ItemList", "itemListElement" => [{"@type" => "ListItem", "position" => 1}]}, "itemListElement"]
    ].each do |item, field|
      assert_empty registry.warnings(item)
      assert_empty registry.validate(item)
      refute_empty registry.validate(item.merge(field => 42))
    end
  end

  def test_dataset_recommendations_do_not_assume_optional_context
    registry = Crawlscope::SchemaRegistry.default
    dataset = {"@type" => "Dataset", "name" => "Ratings", "description" => "Aggregated local business ratings and review counts.",
               "creator" => {"@type" => "Organization", "name" => "Example"}, "license" => "https://example.com/license",
               "isAccessibleForFree" => true, "keywords" => ["ratings"], "variableMeasured" => ["rating"],
               "url" => "https://example.com/ratings"}
    assert_empty registry.warnings(dataset)
    refute_empty registry.validate(dataset.merge("sameAs" => 42))
    refute_empty registry.validate(dataset.merge("version" => {}))
  end

  def test_software_source_code_accepts_repositories_and_standalone_snippets
    registry = Crawlscope::SchemaRegistry.default
    source = {"@type" => "SoftwareSourceCode", "name" => "Example",
              "codeRepository" => "https://example.com/source", "programmingLanguage" => "Ruby"}
    snippet = {"@type" => "SoftwareSourceCode", "codeSampleType" => "inline",
               "programmingLanguage" => {"@type" => "ComputerLanguage", "name" => "Ruby"}}

    [source, snippet].each do |item|
      assert_empty registry.warnings(item)
      assert_empty registry.validate(item)
    end
    assert_equal ["codeRepository"], registry.validate(source.merge("codeRepository" => "::::")).map { |error| error.fetch(:field) }
    assert_equal ["programmingLanguage"], registry.validate(snippet.merge("programmingLanguage" => 42)).map { |error| error.fetch(:field) }
  end

  def test_dataset_required_properties_and_download_validation
    registry = Crawlscope::SchemaRegistry.default
    dataset = {"@type" => "Dataset", "name" => "Ratings", "description" => "Aggregated local business ratings and review counts."}
    assert_empty registry.validate(dataset)
    refute_empty registry.validate(dataset.except("name"))
    refute_empty registry.validate(dataset.merge("description" => "Too short"))
    refute_empty registry.validate(dataset.merge("distribution" => [{"@type" => "DataDownload"}]))
    refute_empty registry.validate(dataset.merge("license" => 42))
    assert_empty registry.validate(dataset.merge("license" => {"@type" => "CreativeWork", "url" => "https://example.com/license"}))
    assert_empty registry.validate(dataset.merge("distribution" => [{"@type" => "DataDownload", "contentUrl" => "https://example.com/data.csv"}]))
    assert_includes registry.warnings(dataset).map { |warning| warning[:field] }, "license"
    refute_includes registry.warnings(dataset.merge("license" => "https://example.com/license")).map { |warning| warning[:field] }, "license"
    assert_includes registry.warnings(dataset.merge("license" => "")).map { |warning| warning[:field] }, "license"
    assert registry.registered?("DataCatalog")
    assert registry.registered?("DataDownload")
  end

  def test_warnings_respect_registered_recommendations_and_multiple_types
    registry = Crawlscope::SchemaRegistry.default
    registry.register("CustomThing", {type: "object", recommended: %w[available name]})
    data = {"@type" => ["CustomThing", "UnregisteredThing"], "available" => false}
    warnings = registry.warnings(data)
    assert_equal %w[name @type], warnings.map { |warning| warning[:field] }
    assert_empty registry.validate(data)
    assert_empty registry.warnings(data.merge("@type" => "CustomThing", "name" => "Example"))
    assert_empty registry.warnings({"@type" => "WebPage"})
    assert_equal warnings, registry.warnings({"@graph" => [data]})
    assert_equal warnings, registry.dup.warnings(data)
    refute_empty registry.validate({"@type" => ["WebPage", "Article"]})
  end

  def test_graph_checks_preserve_context_overrides_and_finding_order
    registry = Crawlscope::SchemaRegistry.default
    faq = {"@type" => "FAQPage", "mainEntity" => [
      {"@type" => "Question", "name" => "Question", "acceptedAnswer" => {"@type" => "Answer", "text" => "Answer"}}
    ]}
    document = {"@context" => "https://schema.org", "@type" => ["Article", "Organization"], "@graph" => [
      faq, faq.merge("@context" => "https://example.com"), {"@type" => "Article"}
    ]}

    errors = registry.validate(document)

    assert_equal %w[FAQPage Article Article Organization], errors.map { |error| error.fetch(:type) }
    refute faq.key?("@context")
    assert_empty registry.warnings(document)
  end

  def test_registered_recommendations_and_downloads_follow_current_registry
    registry = Crawlscope::SchemaRegistry.new(schemas: {
      "Dataset" => {type: "object", recommended: %w[enabled count label]},
      "DataDownload" => {"type" => "object", "recommended" => ["encodingFormat"]}
    })
    dataset = {"@type" => "Dataset", "enabled" => false, "count" => 0, "label" => "  ",
               "distribution" => [{"contentUrl" => "https://example.com/data.csv"}, {"encodingFormat" => "text/csv"}]}
    assert_equal [["Dataset", "label"], ["DataDownload", "encodingFormat"]],
      registry.warnings(dataset).map { |warning| warning.values_at(:type, :field) }
    copy = registry.dup
    copy.fetch("Dataset").fetch(:recommended) << "license"
    assert_equal %w[label license encodingFormat], copy.warnings(dataset).map { |warning| warning.fetch(:field) }
    assert_equal %w[label encodingFormat], registry.warnings(dataset).map { |warning| warning.fetch(:field) }
    registry.register("DataDownload", {type: "object"})
    assert_equal ["label"], registry.warnings(dataset).map { |warning| warning.fetch(:field) }
  end

  def test_validate_accepts_arrays_graphs_unknown_types_and_non_hashes
    registry = Crawlscope::SchemaRegistry.default

    errors = registry.validate(
      [
        "ignored",
        {"@type" => "UnknownThing"},
        {
          "@graph" => [
            {"@type" => "Article"},
            {"@type" => "WebSite", "name" => "Example"}
          ]
        }
      ]
    )

    assert_equal ["Article"], errors.map { |error| error[:type] }
  end
end
