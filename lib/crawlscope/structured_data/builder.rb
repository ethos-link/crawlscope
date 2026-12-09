# frozen_string_literal: true

module Crawlscope
  module StructuredData
    class Builder
      CONTEXT = Properties::CONTEXT

      def initialize(base_url: nil, organization: {}, language: (I18n.locale.to_s if defined?(I18n)))
        @base_url = base_url&.dup
        @organization = Properties.normalize(organization)
        @language = language&.dup
      end

      def organization(name: @organization["name"], url: @organization["url"] || @base_url, **properties)
        attributes = @organization.merge(properties.transform_keys { |key| Properties.name(key) })
        attributes["logo"] = {"@type" => "ImageObject", "url" => attributes["logo"]} if attributes["logo"].is_a?(String)
        node("Organization", **attributes.merge("name" => name, "url" => url))
      end

      def person(name:, **properties)
        node("Person", name: name, **properties)
      end

      def website(name:, url: @base_url, **properties)
        node("WebSite", name: name, url: url, in_language: @language, **properties)
      end

      def webpage(name:, url:, type: "WebPage", **properties)
        node(type, name: name, url: url, in_language: @language, **properties)
      end

      def collection_page(name:, url:, **properties)
        webpage(name: name, url: url, type: "CollectionPage", **properties)
      end

      def item_list(items, **properties)
        node("ItemList", item_list_element: positioned(items, "ListItem"), **properties)
      end

      def breadcrumb(items)
        node("BreadcrumbList", item_list_element: positioned(items, "ListItem"))
      end

      def article(headline:, type: "Article", publisher: default_publisher, **properties)
        node(type, headline: headline, publisher: publisher, in_language: @language, **properties)
      end

      def faq(items)
        questions = items.map do |item|
          question, answer = item.transform_keys(&:to_s).values_at("question", "answer")
          {"@type" => "Question", "name" => question, "acceptedAnswer" => {"@type" => "Answer", "text" => answer}}
        end
        node("FAQPage", main_entity: questions)
      end

      def how_to(name:, steps:, **properties)
        node("HowTo", name: name, in_language: @language, step: positioned(steps, "HowToStep"), **properties)
      end

      def software_application(name:, publisher: default_publisher, **properties)
        node("SoftwareApplication", name: name, publisher: publisher, **properties)
      end

      def web_application(name:, publisher: default_publisher, **properties)
        node("WebApplication", name: name, publisher: publisher, **properties)
      end

      def product(name:, **properties)
        node("Product", name: name, **properties)
      end

      def offer(**properties)
        node("Offer", **properties)
      end

      def local_business(name:, type: "LocalBusiness", **properties)
        node(type, name: name, **properties)
      end

      def postal_address(**properties)
        node("PostalAddress", **properties)
      end

      def geo_coordinates(latitude:, longitude:)
        node("GeoCoordinates", latitude: latitude, longitude: longitude)
      end

      def opening_hours(**properties)
        node("OpeningHoursSpecification", **properties)
      end

      def dataset(name:, description:, **properties)
        node("Dataset", name: name, description: description, in_language: @language, **properties)
      end

      def data_catalog(name:, **properties)
        node("DataCatalog", name: name, **properties)
      end

      def data_download(content_url:, **properties)
        node("DataDownload", content_url: content_url, **properties)
      end

      def node(type, **properties)
        {"@context" => CONTEXT}.merge(nested(type, **properties))
      end

      def graph(*nodes)
        {"@context" => CONTEXT, "@graph" => nodes.map { |entry| entry.reject { |key, value| key == "@context" && value == CONTEXT } }}
      end

      private

      def default_publisher
        organization.except("@context") if @organization["name"]
      end

      def positioned(items, type)
        items.map.with_index(1) { |item, position| item.transform_keys { |key| Properties.name(key) }.merge("position" => position, "@type" => type) }
      end

      def nested(type, **properties)
        Properties.normalize(properties).except("@context").merge("@type" => type)
      end
    end
  end
end
