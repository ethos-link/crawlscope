# frozen_string_literal: true

module Crawlscope
  module LinkMap
    class Graph
      def initialize(responses:, occurrences:, depths:, sitemap:, inventory:, manifest:, roots:, exclusions:, robots:, truncated:)
        @responses = responses
        @occurrences = occurrences
        @depths = depths
        @sitemap = sitemap.to_set
        @inventory = inventory.to_set
        @manifest = manifest
        @roots = roots
        @exclusions = exclusions
        @robots = robots
        @truncated = truncated
        @issues = IssueCollection.new
      end

      def report
        occurrences = @occurrences.map { |edge| annotate(edge) }
          .sort_by { |edge| edge.values.map(&:to_s) }
        by_pair = occurrences.reject { |edge| edge[:target_url].nil? }
          .group_by { |edge| edge.values_at(:source_url, :target_url) }
        pairs = by_pair.sort.map do |(source, target), edges|
          {
            source_url: source, target_url: target, occurrences: edges.size,
            contextual_occurrences: edges.count { |edge| edge[:contextual] },
            followable_occurrences: edges.count { |edge| !edge[:nofollow] }
          }
        end
        inbound = pairs.group_by { |edge| edge[:target_url] }
        nodes = build_nodes(inbound)
        clusters = unreachable_clusters(nodes, pairs)
        clusters.each do |members|
          issue(:unreachable_cluster, members.first, "Review how users can enter this cluster from an entry root.", urls: members)
        end
        expected = check_manifest(by_pair)

        Report.new(
          roots: @roots, robots: @robots, exclusions: @exclusions.sort.to_h,
          nodes: nodes, occurrences: occurrences, pairs: pairs, expected_edges: expected,
          unreachable_clusters: clusters, issues: @issues.map(&:to_h)
        )
      end

      private

      def annotate(edge)
        target = @responses.fetch(edge[:target_url], {})
        edge.merge(
          resolved_url: target[:resolved_url], canonical_url: target[:canonical_url],
          status: target[:status], resolved_status: target[:resolved_status], indexable: target[:indexable],
          coverage: edge[:exclusion] || target.fetch(:coverage, "unobserved")
        )
      end

      def build_nodes(inbound)
        urls = @sitemap | @inventory | @responses.keys | @manifest.pages.keys | @roots | inbound.keys
        @manifest.edges.each { |edge| urls.merge(edge.values_at(:source_url, :target_url)) }
        urls.sort.map do |url|
          response = @responses.fetch(url, {})
          pairs = inbound.fetch(url, []).reject { |pair| pair[:source_url] == url }
          node = {
            url: url, sitemap: @sitemap.include?(url), inventory: @inventory.include?(url), entry_root: @roots.include?(url),
            coverage: "unobserved", click_depth: @depths[url],
            outgoing_complete: (response[:html] && !response[:redirect]) ? !@truncated.include?(url) : nil,
            sitemap_reached: @sitemap.include?(url) ? @depths.key?(url) : nil,
            inventory_reached: @inventory.include?(url) ? @depths.key?(url) : nil,
            inbound_sources: pairs.size, contextual_inbound_sources: pairs.count { |pair| pair[:contextual_occurrences].positive? },
            sitemap_only: @sitemap.include?(url) && !@depths.key?(url) && pairs.empty?
          }.merge(response).merge(@manifest.pages.fetch(url, {}))
          diagnose_node(node, pairs)
          node
        end
      end

      def diagnose_node(node, pairs)
        url = node.fetch(:url)
        sources = pairs.map { |pair| pair[:source_url] }
        if node[:html]
          if node[:sitemap_only]
            issue(:sitemap_only, url, "Review whether an entry-root path should link to this sitemap URL.")
          end
          if node[:contextual_inbound_sources].zero?
            issue(:no_contextual_inlinks, url, "Review relevant pages that could link here in their main content.", source_urls: sources) unless node[:entry_root]
          end
        end
        if node[:priority] && node[:click_depth].nil?
          issue(:priority_unreached, url, "Check coverage, then review a relevant path from an entry root.")
        end
        if node[:coverage] == "fetch_failed"
          issue(:link_map_fetch_failed, url, "Retry this URL and review crawl coverage.", source_urls: sources)
        elsif node[:resolved_status].to_i >= 400
          issue(:broken_target, url, "Review the URLs linking here and update broken links.", source_urls: sources, status: node[:resolved_status])
        end
        if node[:redirect]
          issue(:redirect_target, url, "Review direct links to this redirect and update them when appropriate.", source_urls: sources,
            resolved_url: node[:resolved_url], exclusion: node[:redirect_exclusion])
        end
        if node[:noncanonical]
          issue(:noncanonical_target, url, "Review direct links and the declared canonical URL.", source_urls: sources,
            canonical_url: node[:canonical_url], exclusion: node[:canonical_exclusion])
        end
      end

      def check_manifest(by_pair)
        @manifest.edges.map do |edge|
          source, target = edge.values_at(:source_url, :target_url)
          matches = by_pair.fetch([source, target], []).any? { |link| !edge[:position] || link[:position] == edge[:position] }
          state = if matches
            "observed"
          elsif edge[:approved_exception]
            "excepted"
          elsif !@responses.dig(source, :html) || @responses.dig(source, :redirect) || @truncated.include?(source)
            "unknown"
          else
            "missing"
          end
          if state == "missing" || state == "unknown"
            action = if state == "missing"
              "Review whether a relevant link from this source should point to the expected target."
            else
              "Verify the source page and retry with sufficient coverage."
            end
            code = (state == "missing") ? :missing_expected_edge : :unknown_expected_edge
            issue(code, source, action, **edge)
          end
          edge.merge(state: state)
        end
      end

      def unreachable_clusters(nodes, pairs)
        neighbors = nodes.select { |node| node[:html] && node[:click_depth].nil? && !node[:redirect] }
          .to_h { |node| [node[:url], []] }
        pairs.each do |pair|
          source, target = pair.values_at(:source_url, :target_url)
          next if pair[:followable_occurrences].zero? || !neighbors.key?(source) || !neighbors.key?(target)

          neighbors[source] << target
          neighbors[target] << source
        end

        clusters = []
        until neighbors.empty?
          pending = [neighbors.first.first]
          members = []
          pending.each do |url|
            links = neighbors.delete(url)
            next unless links

            members << url
            pending.concat(links)
          end
          clusters << members.sort if members.size > 1
        end
        clusters
      end

      def issue(code, url, message, **details)
        @issues.add(code: code, severity: :notice, category: :link_map, url: url, message: message, details: details)
      end
    end
  end
end
