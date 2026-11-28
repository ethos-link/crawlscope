# frozen_string_literal: true

require "csv"
require "json"
require "shellwords"

module Crawlscope
  module LinkMap
    class Report
      VERSION = 1

      CSV_FIELDS = {
        nodes: %i[url sitemap inventory entry_root coverage click_depth outgoing_complete sitemap_reached inventory_reached inbound_sources contextual_inbound_sources sitemap_only priority page_type cluster status resolved_status resolved_url html canonical_url canonical_exclusion noncanonical indexable redirect redirect_exclusion],
        occurrences: %i[source_url raw_href target_url anchor_text image_alt rel position contextual exclusion nofollow resolved_url canonical_url status resolved_status indexable coverage],
        pairs: %i[source_url target_url occurrences contextual_occurrences followable_occurrences],
        expected_edges: %i[source_url target_url type reason position approved_exception state],
        issues: %i[code severity category url message details]
      }.freeze

      def initialize(**data)
        @data = {version: VERSION, view: "all", **data}
      end

      def to_h(view: :all, cluster: nil, priority: false)
        view = view.to_s
        raise ConfigurationError, "Link map view must be all or contextual" unless %w[all contextual].include?(view)

        result = @data.merge(view: view, filters: {cluster: cluster, priority: priority})
        if view == "contextual"
          result[:occurrences] = result[:occurrences].select { |edge| edge[:contextual] }
          result[:pairs] = result[:pairs].filter_map do |pair|
            count = pair[:contextual_occurrences]
            next if count.zero?

            pair.merge(occurrences: count)
          end
          followable = result[:occurrences].reject { |edge| edge[:nofollow] }
            .map { |edge| edge.values_at(:source_url, :target_url) }.tally
          result[:pairs] = result[:pairs].map do |pair|
            pair.merge(followable_occurrences: followable.fetch(pair.values_at(:source_url, :target_url), 0))
          end
        end
        return result unless cluster || priority

        filter(result, cluster, priority)
      end

      def write(io, format: :json, table: :occurrences, sitemap_path: nil, invocation: :cli, **filters)
        return write_summary(io, sitemap_path: sitemap_path, invocation: invocation, **filters) if format.to_s == "text"

        data = to_h(**filters)
        case format.to_s
        when "json"
          io.puts(JSON.generate(data))
        when "csv"
          write_csv(io, data, table.to_sym)
        when "dot"
          write_dot(io, data)
        else
          raise ConfigurationError, "Link map format must be json, csv, dot, or text"
        end
      end

      def write_summary(io, sitemap_path: nil, source: "Public HTTP crawl", invocation: :cli, **filters)
        data = to_h(**filters)
        sitemap = data[:nodes].select { |node| node[:sitemap] }
        html = sitemap.select { |node| node[:html] }
        reached = html.count { |node| node[:sitemap_reached] }
        no_context = data[:issues].count { |issue| issue[:code] == :no_contextual_inlinks }
        partial = data[:exclusions].keys.any? { |key| key.start_with?("sitemap:", "page:") || key == "link:edge_limit" }

        io.puts("Internal link map", "  #{source}", "  Entry roots: #{data[:roots].join(", ")}")
        io.puts("  Entry root HTML unavailable in this snapshot.") unless @data[:nodes].any? { |node| node[:entry_root] && node[:html] }
        rows = [
          ["Sitemap URLs reached", "#{reached} / #{sitemap.size}"],
          ["HTML URLs with no observed path", html.size - reached],
          ["Sitemap URLs without verified HTML", sitemap.size - html.size],
          ["Unique internal link pairs", data[:pairs].size],
          ["Internal link occurrences", data[:occurrences].count { |edge| edge[:target_url] }],
          ["Pages with no contextual inlinks", no_context],
          ["Unreachable clusters", data[:unreachable_clusters].size]
        ]
        width = rows.map { |label, _| label.length }.max
        io.puts("")
        rows.each { |label, value| io.puts("  %-*s  %s" % [width, label, value]) }
        io.puts("  Coverage is partial. Review exclusions in the full report.") if partial || html.size < sitemap.size
        write_export_commands(io, sitemap_path: sitemap_path, roots: data[:roots], invocation: invocation)
      end

      def self.diff(before, after)
        before, after = [before, after].map do |snapshot|
          snapshot = JSON.parse(JSON.generate(snapshot))
          unless snapshot.is_a?(Hash) && snapshot["version"] == VERSION &&
              %w[nodes occurrences pairs expected_edges].all? { |key| snapshot[key].is_a?(Array) }
            raise ConfigurationError, "Diff requires version #{VERSION} link map snapshots"
          end
          snapshot
        end
        unless before.values_at("roots", "view", "filters") == after.values_at("roots", "view", "filters")
          raise ConfigurationError, "Diff requires matching roots, view, and filters"
        end

        {
          nodes: changes(before["nodes"], after["nodes"]) { |row| row.fetch("url") },
          pairs: changes(*[before, after].map { |data| pair_records(data) }) { |row| row.values_at("source_url", "target_url") },
          expected_edges: changes(before["expected_edges"], after["expected_edges"]) { |row| row.except("state").sort }
        }
      end

      def self.pair_records(data)
        by_pair = data.fetch("occurrences").group_by { |edge| edge.values_at("source_url", "target_url") }
        data.fetch("pairs").map do |pair|
          pair.merge("links" => by_pair.fetch(pair.values_at("source_url", "target_url"), []))
        end
      end
      private_class_method :pair_records

      def self.changes(before, after)
        old = before.to_h { |row| [yield(row), row] }
        new = after.to_h { |row| [yield(row), row] }
        {
          added: (new.keys - old.keys).map { |key| new.fetch(key) },
          removed: (old.keys - new.keys).map { |key| old.fetch(key) },
          changed: (old.keys & new.keys).filter_map do |key|
            {before: old.fetch(key), after: new.fetch(key)} if old[key] != new[key]
          end
        }
      end
      private_class_method :changes

      private

      def write_export_commands(io, sitemap_path:, roots:, invocation:)
        scope = Scope.new(roots.first, paths: ["/"], exclude_paths: [])
        sitemap = sitemap_path.to_s
        if sitemap.empty? || sitemap == "#{scope.origin}/sitemap.xml" ||
            (Url.remote?(sitemap) && !scope.resolve(sitemap, control: true).first)
          sitemap = nil
        end

        if invocation == :rake
          arguments = "URL=#{scope.origin.shellescape}"
          arguments += " SITEMAP=#{sitemap.shellescape}" if sitemap
          json = "rake crawlscope:link_map #{arguments}"
          csv = "rake 'crawlscope:link_map[,,csv,nodes]' #{arguments}"
          dot = "rake 'crawlscope:link_map[,,dot]' #{arguments}"
        else
          argv = ["crawlscope", "link-map", "--url", scope.origin]
          argv.concat(["--sitemap", sitemap]) if sitemap
          roots.each { |root| argv.concat(["--root", root]) } unless roots == ["#{scope.origin}/"]
          json = argv.shelljoin
          csv = "#{json} --format csv --table nodes"
          dot = "#{json} --format dot"
        end

        io.puts("", "  Export from a public HTTP crawl")
        io.puts("    JSON  #{json} > links.json")
        io.puts("    CSV   #{csv} > nodes.csv")
        io.puts("    DOT   #{dot} > links.dot")
        io.puts("    SVG   sfdp -Gsplines=line -Tsvg links.dot -o links.svg")
      end

      def filter(data, cluster, priority)
        selected = data[:nodes].filter_map do |node|
          node[:url] if (!cluster || node[:cluster] == cluster) && (!priority || node[:priority])
        end.to_set
        visible = selected.dup
        %i[occurrences pairs expected_edges].each do |table|
          data[table] = data[table].select do |edge|
            source, target = edge.values_at(:source_url, :target_url)
            next false unless selected.include?(source) || selected.include?(target)

            visible << source
            visible << target if target
            true
          end
        end
        data[:nodes] = data[:nodes].select { |node| visible.include?(node[:url]) }
        data[:issues] = data[:issues].select { |issue| visible.include?(issue[:url]) }
        data[:unreachable_clusters] = data[:unreachable_clusters].select { |urls| urls.any? { |url| selected.include?(url) } }
        data
      end

      def write_csv(io, data, table)
        fields = CSV_FIELDS[table]
        raise ConfigurationError, "Unknown link map CSV table" unless fields

        csv = CSV.new(io)
        csv << fields
        data.fetch(table).each do |row|
          csv << fields.map do |field|
            value = row[field]
            value = JSON.generate(value) if value.is_a?(Array) || value.is_a?(Hash)
            (value.is_a?(String) && value.match?(/\A\s*[=+@-]|\A[\t\r\n]/)) ? "'#{value}" : value
          end
        end
      end

      def write_dot(io, data)
        io.puts("digraph link_map {", "  rankdir=LR;")
        data[:nodes].each do |node|
          url = JSON.generate(node[:url])
          attributes = []
          attributes << "shape=box" if node[:entry_root]
          attributes << "style=dashed" if node[:click_depth].nil?
          attributes << "peripheries=2" if node[:priority]
          io.puts("  #{url} [#{attributes.join(", ")}];")
        end
        data[:pairs].each do |pair|
          source, target = pair.values_at(:source_url, :target_url).map { |url| JSON.generate(url) }
          io.puts("  #{source} -> #{target} [label=\"#{pair.fetch(:occurrences)}\"];")
        end
        io.puts("}")
      end
    end
  end
end
