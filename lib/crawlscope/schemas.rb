# frozen_string_literal: true

module Crawlscope
  class Schemas
    # Draft 4 omits date; the native Draft 3 format checks real calendar dates.
    DATE_OR_DATE_TIME = {
      anyOf: [
        {type: "string", format: "date-time"},
        {"$schema" => "http://json-schema.org/draft-03/schema#", "type" => "string", "format" => "date"}
      ]
    }.freeze

    FAQ_PAGE = {
      "type" => "object",
      "required" => ["@context", "@type", "mainEntity"],
      "properties" => {
        "@context" => {"const" => "https://schema.org"},
        "@type" => {"const" => "FAQPage"},
        "mainEntity" => {
          "type" => "array",
          "minItems" => 1,
          "items" => {"$ref" => "#/definitions/Question"}
        }
      },
      "definitions" => {
        "Question" => {
          "type" => "object",
          "required" => ["@type", "name", "acceptedAnswer"],
          "properties" => {
            "@type" => {"const" => "Question"},
            "name" => {"type" => "string"},
            "acceptedAnswer" => {"$ref" => "#/definitions/Answer"}
          }
        },
        "Answer" => {
          "type" => "object",
          "required" => ["@type", "text"],
          "properties" => {
            "@type" => {"const" => "Answer"},
            "text" => {"type" => "string"}
          }
        }
      }
    }.freeze

    ARTICLE = {
      type: "object",
      required: ["@type", "headline"],
      properties: {
        "@type" => {enum: ["Article", "NewsArticle", "BlogPosting", "TechArticle"]},
        :headline => {type: "string", maxLength: 110},
        :image => {type: "string", format: "uri"},
        :datePublished => DATE_OR_DATE_TIME,
        :dateModified => DATE_OR_DATE_TIME,
        :author => {type: "object"},
        :publisher => {type: "object"}
      }
    }.freeze

    ORGANIZATION = {
      type: "object",
      required: ["@type", "name"],
      properties: {
        "@type" => {const: "Organization"},
        :name => {type: "string"},
        :url => {type: "string", format: "uri"},
        :logo => {
          anyOf: [
            {type: "string", format: "uri"},
            {
              type: "object",
              required: ["@type", "url"],
              properties: {
                "@type" => {const: "ImageObject"},
                :url => {type: "string", format: "uri"}
              }
            }
          ]
        },
        :description => {type: "string"}
      }
    }.freeze

    IMAGE_OBJECT = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "ImageObject"},
        :url => {type: "string", format: "uri"},
        :contentUrl => {type: "string", format: "uri"},
        :thumbnail => {type: ["string", "object"]}
      }
    }.freeze

    OFFER = {
      type: "object",
      additionalProperties: true,
      required: ["@type"],
      properties: {
        "@type" => {const: "Offer"},
        :name => {type: ["string", "null"]},
        :price => {type: ["string", "number"]},
        :priceCurrency => {type: ["string", "null"]},
        :priceSpecification => {type: ["object", "null"]},
        :availability => {type: "string"},
        :shippingDetails => {type: "object"},
        :hasMerchantReturnPolicy => {type: "boolean"},
        :merchantReturnPolicy => {type: "object"},
        :url => {type: "string", format: "uri"},
        :eligibleQuantity => {type: "object"},
        :additionalProperty => {type: "array", items: {type: "object"}}
      }
    }.freeze

    RATING = {
      type: "object",
      required: ["@type", "ratingValue"],
      properties: {
        "@type" => {const: "Rating"},
        :ratingValue => {type: ["string", "number"]},
        :bestRating => {type: ["string", "number"]},
        :worstRating => {type: ["string", "number"]}
      }
    }.freeze

    REVIEW = {
      type: "object",
      required: ["@type", "itemReviewed"],
      properties: {
        "@type" => {const: "Review"},
        :itemReviewed => {type: "object"},
        :reviewRating => RATING,
        :author => {type: ["object", "string"]},
        :datePublished => DATE_OR_DATE_TIME,
        :reviewBody => {type: "string"}
      }
    }.freeze

    REVIEW_SNIPPET = {
      type: "object",
      required: ["@type", "reviewRating"],
      properties: {
        "@type" => {const: "Review"},
        :reviewRating => RATING,
        :author => {type: ["object", "string"]},
        :reviewBody => {type: "string"},
        :datePublished => DATE_OR_DATE_TIME
      }
    }.freeze

    AGGREGATE_RATING = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "AggregateRating"},
        :ratingValue => {type: ["string", "number"]},
        :ratingCount => {type: "integer"},
        :reviewCount => {type: "integer"},
        :bestRating => {type: ["string", "number"]},
        :worstRating => {type: ["string", "number"]}
      }
    }.freeze

    SOFTWARE_APPLICATION = {
      type: "object",
      required: ["@type", "name"],
      properties: {
        "@type" => {const: "SoftwareApplication"},
        :name => {type: "string"},
        :applicationCategory => {type: "string"},
        :description => {type: "string"},
        :offers => {
          anyOf: [
            OFFER,
            {type: "array", items: OFFER}
          ]
        },
        :featureList => {type: ["string", "array"]},
        :aggregateRating => AGGREGATE_RATING,
        :review => REVIEW_SNIPPET
      }
    }.freeze

    SOFTWARE_SOURCE_CODE = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "SoftwareSourceCode"},
        :name => {type: "string"},
        :codeRepository => {type: "string", format: "uri"},
        :codeSampleType => {type: "string"},
        :programmingLanguage => {type: ["string", "object"]},
        :runtimePlatform => {type: ["string", "object"]},
        :targetProduct => {type: "object"}
      }
    }.freeze

    WEB_APPLICATION = {
      type: "object",
      required: ["@type", "name"],
      properties: {
        "@type" => {const: "WebApplication"},
        :name => {type: "string"},
        :applicationCategory => {type: "string"},
        :description => {type: "string"},
        :operatingSystem => {type: "string"},
        :url => {type: "string", format: "uri"},
        :offers => {
          anyOf: [
            OFFER,
            {type: "array", items: OFFER}
          ]
        },
        :featureList => {type: ["string", "array"]},
        :aggregateRating => AGGREGATE_RATING,
        :review => REVIEW_SNIPPET
      }
    }.freeze

    HOW_TO = {
      type: "object",
      required: ["@type", "name", "step"],
      properties: {
        "@type" => {const: "HowTo"},
        :name => {type: "string"},
        :description => {type: "string"},
        :step => {
          type: "array",
          minItems: 1,
          items: {
            type: "object",
            required: ["@type", "name", "text"],
            properties: {
              "@type" => {const: "HowToStep"},
              :name => {type: "string"},
              :text => {type: "string"},
              :position => {type: "integer", minimum: 1}
            }
          }
        }
      }
    }.freeze

    CONTACT_PAGE = {
      type: "object",
      required: ["@type", "name"],
      properties: {
        "@type" => {const: "ContactPage"},
        :name => {type: "string"},
        :description => {type: "string"},
        :url => {type: "string", format: "uri"}
      }
    }.freeze

    PRODUCT = {
      type: "object",
      required: ["@type", "name"],
      properties: {
        "@type" => {const: "Product"},
        :name => {type: "string"},
        :image => {
          anyOf: [
            {type: "string", format: "uri"},
            IMAGE_OBJECT,
            {type: "array", items: {anyOf: [{type: "string", format: "uri"}, IMAGE_OBJECT]}}
          ]
        },
        :description => {type: "string"},
        :offers => {
          anyOf: [
            OFFER,
            {type: "array", items: OFFER}
          ]
        }
      }
    }.freeze

    RECIPE = {
      type: "object",
      required: ["@type", "name"],
      properties: {
        "@type" => {const: "Recipe"},
        :name => {type: "string"},
        :image => {type: ["string", "array"]},
        :recipeIngredient => {type: "array", items: {type: "string"}},
        :recipeInstructions => {type: ["string", "array"]}
      }
    }.freeze

    EVENT = {
      type: "object",
      required: ["@type", "name", "startDate"],
      properties: {
        "@type" => {const: "Event"},
        :name => {type: "string"},
        :startDate => {type: "string", format: "date-time"},
        :endDate => {type: "string", format: "date-time"},
        :location => {type: "object"}
      }
    }.freeze

    VIDEO_OBJECT = {
      type: "object",
      required: ["@type", "name", "description"],
      properties: {
        "@type" => {const: "VideoObject"},
        :name => {type: "string"},
        :description => {type: "string"},
        :thumbnailUrl => {type: "string", format: "uri"},
        :uploadDate => {type: "string", format: "date-time"}
      }
    }.freeze

    WEBSITE = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "WebSite"},
        :name => {type: "string"},
        :url => {type: "string", format: "uri"},
        :potentialAction => {type: "object"}
      }
    }.freeze

    BREADCRUMB_LIST = {
      type: "object",
      required: ["@type", "itemListElement"],
      properties: {
        "@type" => {const: "BreadcrumbList"},
        :itemListElement => {
          type: "array",
          minItems: 1,
          items: {
            type: "object",
            required: ["@type", "position", "name", "item"],
            properties: {
              "@type" => {const: "ListItem"},
              :position => {type: "integer", minimum: 1},
              :name => {type: "string"},
              :item => {type: "string", format: "uri"}
            }
          }
        }
      }
    }.freeze

    WEB_PAGE = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "WebPage"}
      }
    }.freeze

    PERSON = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "Person"},
        :name => {type: "string", minLength: 1},
        :url => {type: "string", format: "uri"},
        :sameAs => {anyOf: [{type: "string", format: "uri"}, {type: "array", items: {type: "string", format: "uri"}}]},
        :description => {type: "string"},
        :jobTitle => {type: ["string", "object"]},
        :worksFor => {type: ["object", "array"]}
      }
    }.freeze

    COLLECTION_PAGE = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "CollectionPage"},
        :name => {type: "string", minLength: 1},
        :url => {type: "string", format: "uri"},
        :description => {type: "string"}
      }
    }.freeze

    ITEM_LIST = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "ItemList"},
        :name => {type: "string"},
        :url => {type: "string", format: "uri"},
        :itemListElement => {anyOf: [{type: ["string", "object"]}, {type: "array", items: {type: ["string", "object"]}}]},
        :numberOfItems => {type: "integer", minimum: 0}
      }
    }.freeze

    JOB_POSTING = {
      type: "object",
      additionalProperties: true,
      required: ["@type", "title", "description", "datePosted", "hiringOrganization"],
      properties: {
        "@context" => {enum: ["https://schema.org", "https://schema.org/"]},
        "@type" => {const: "JobPosting"},
        :title => {type: "string"},
        :description => {type: "string"},
        :identifier => {type: "object"},
        :datePosted => {type: "string"},
        :validThrough => {type: "string"},
        :employmentType => {
          anyOf: [
            {type: "string"},
            {type: "array", minItems: 1, items: {type: "string"}}
          ]
        },
        :directApply => {type: "boolean"},
        :hiringOrganization => {
          type: "object",
          required: ["@type", "name"],
          properties: {
            "@type" => {const: "Organization"},
            :name => {type: "string"},
            :sameAs => {type: "string", format: "uri"},
            :logo => {type: "string", format: "uri"}
          }
        },
        :applicantLocationRequirements => {
          anyOf: [
            {type: "object"},
            {type: "array", minItems: 1, items: {type: "object"}}
          ]
        },
        :jobLocationType => {type: "string"},
        :jobLocation => {
          anyOf: [
            {type: "object"},
            {type: "array", minItems: 1, items: {type: "object"}}
          ]
        },
        :baseSalary => {type: "object"}
      },
      anyOf: [
        {required: ["jobLocation"]},
        {required: ["jobLocationType", "applicantLocationRequirements"]}
      ]
    }.freeze

    DATA_DOWNLOAD = {
      type: "object",
      required: %w[contentUrl],
      recommended: %w[encodingFormat],
      properties: {
        contentUrl: {type: "string", format: "uri"},
        encodingFormat: {type: "string", minLength: 1}
      }
    }.freeze

    DATA_CATALOG = {
      type: "object",
      properties: {
        name: {type: "string", minLength: 1},
        description: {type: "string"},
        url: {type: "string", format: "uri"}
      }
    }.freeze

    DATASET = {
      type: "object",
      required: %w[name description],
      recommended: %w[creator isAccessibleForFree keywords license variableMeasured url],
      properties: {
        name: {type: "string", minLength: 1},
        description: {type: "string", minLength: 50, maxLength: 5000},
        license: {anyOf: [{type: "string", format: "uri"}, {type: "object", required: ["url"], properties: {url: {type: "string", format: "uri"}}}]},
        isAccessibleForFree: {type: "boolean"},
        url: {type: "string", format: "uri"},
        alternateName: {type: ["string", "array"]},
        citation: {type: ["string", "object", "array"]},
        funder: {type: ["object", "array"]},
        identifier: {type: ["string", "object", "array"]},
        sameAs: {anyOf: [{type: "string", format: "uri"}, {type: "array", items: {type: "string", format: "uri"}}]},
        version: {type: ["string", "number"]},
        measurementTechnique: {type: ["string", "object", "array"]},
        spatialCoverage: {type: ["string", "object", "array"]},
        temporalCoverage: {type: ["string", "array"]},
        includedInDataCatalog: {type: ["object", "array"]},
        distribution: {anyOf: [DATA_DOWNLOAD, {type: "array", minItems: 1, items: DATA_DOWNLOAD}]}
      }
    }.freeze

    POSTAL_ADDRESS = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "PostalAddress"},
        :streetAddress => {type: "string"},
        :addressLocality => {type: "string"},
        :addressRegion => {type: "string"},
        :postalCode => {type: "string"},
        :addressCountry => {type: ["string", "object"]}
      }
    }.freeze

    GEO_COORDINATES = {
      type: "object",
      required: ["@type", "latitude", "longitude"],
      properties: {
        "@type" => {const: "GeoCoordinates"},
        :latitude => {type: ["number", "string"]},
        :longitude => {type: ["number", "string"]}
      }
    }.freeze

    OPENING_HOURS = {
      type: "object",
      required: ["@type"],
      properties: {
        "@type" => {const: "OpeningHoursSpecification"},
        :dayOfWeek => {type: ["string", "array"]},
        :opens => {type: "string"},
        :closes => {type: "string"},
        :validFrom => DATE_OR_DATE_TIME,
        :validThrough => DATE_OR_DATE_TIME
      }
    }.freeze

    PLACE_TYPES = %w[
      LocalBusiness Hotel VacationRental Restaurant BarOrPub CafeOrCoffeeShop
      TouristAttraction MedicalBusiness MedicalClinic Dentist VeterinaryCare
      Pharmacy DaySpa BeautySalon HairSalon Store GroceryStore AutoRental
      Park Museum Beach LandmarksOrHistoricalBuildings
    ].freeze

    PLACE = {
      type: "object",
      required: ["@type", "name"],
      properties: {
        "@type" => {enum: PLACE_TYPES},
        :name => {type: "string", minLength: 1},
        :url => {type: "string", format: "uri"},
        :telephone => {type: "string"},
        :address => {anyOf: [{type: "string"}, POSTAL_ADDRESS]},
        :geo => GEO_COORDINATES,
        :openingHoursSpecification => {anyOf: [OPENING_HOURS, {type: "array", items: OPENING_HOURS}]},
        :specialOpeningHoursSpecification => {anyOf: [OPENING_HOURS, {type: "array", items: OPENING_HOURS}]}
      }
    }.freeze

    def self.schemas
      {
        "FAQPage" => FAQ_PAGE,
        "Article" => ARTICLE,
        "NewsArticle" => ARTICLE,
        "BlogPosting" => ARTICLE,
        "TechArticle" => ARTICLE,
        "Organization" => ORGANIZATION,
        "SoftwareApplication" => SOFTWARE_APPLICATION,
        "SoftwareSourceCode" => SOFTWARE_SOURCE_CODE,
        "WebApplication" => WEB_APPLICATION,
        "HowTo" => HOW_TO,
        "ContactPage" => CONTACT_PAGE,
        "Product" => PRODUCT,
        "Review" => REVIEW,
        "WebSite" => WEBSITE,
        "BreadcrumbList" => BREADCRUMB_LIST,
        "Recipe" => RECIPE,
        "Event" => EVENT,
        "VideoObject" => VIDEO_OBJECT,
        "WebPage" => WEB_PAGE,
        "Person" => PERSON,
        "CollectionPage" => COLLECTION_PAGE,
        "ItemList" => ITEM_LIST,
        "JobPosting" => JOB_POSTING,
        "Dataset" => DATASET,
        "DataCatalog" => DATA_CATALOG,
        "DataDownload" => DATA_DOWNLOAD,
        "PostalAddress" => POSTAL_ADDRESS,
        "GeoCoordinates" => GEO_COORDINATES,
        "OpeningHoursSpecification" => OPENING_HOURS
      }.merge(PLACE_TYPES.to_h { |type| [type, PLACE] })
    end
  end
end
