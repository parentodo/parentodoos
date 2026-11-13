#!/usr/bin/env ruby

require "digest"
require "json"
require "net/http"
require "optparse"
require "pathname"
require "time"
require "uri"

DEV_BUNDLE_ID = "com.2pac.parentodo.dev"
ASC_BASE_URL = "https://api.appstoreconnect.apple.com"
ACCEPTED_INTERNAL_STATES = %w[READY_FOR_BETA_TESTING IN_BETA_TESTING].freeze

class GetOnlyAscTransport
  def initialize(token:, http_factory: Net::HTTP)
    @token = token
    @http_factory = http_factory
  end

  def get(url)
    uri = URI(url)
    raise "ASC URL must use HTTPS" unless uri.scheme == "https"
    raise "Unexpected ASC host" unless uri.host == "api.appstoreconnect.apple.com"

    request = Net::HTTP::Get.new(uri)
    request["Authorization"] = "Bearer #{@token.text}"
    request["Accept"] = "application/json"
    response = @http_factory.start(uri.host, uri.port, use_ssl: true) { |http| http.request(request) }
    raise "ASC GET failed with HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)
    JSON.parse(response.body)
  end

  def request(method, _url)
    raise "Only GET requests are permitted" unless method.to_s.upcase == "GET"
  end
end

class TestFlightDevBuildVerifier
  def initialize(transport:, output_dir:, sleeper: ->(seconds) { sleep(seconds) }, clock: -> { Time.now.utc })
    @transport = transport
    @output_dir = Pathname.new(output_dir)
    @sleeper = sleeper
    @clock = clock
    @response_refs = []
  end

  def verify(bundle_id:, version:, build:, poll_interval: 30, timeout: 1_200)
    raise "Bundle ID must be #{DEV_BUNDLE_ID}" unless bundle_id == DEV_BUNDLE_ID
    raise "Version must not be blank" if version.to_s.strip.empty?
    raise "Build must not be blank" if build.to_s.strip.empty?

    app = exactly_one!(paginate(apps_url(bundle_id)), "app")
    raise "ASC app bundle ID mismatch" unless app.dig("attributes", "bundleId") == bundle_id

    deadline = @clock.call + timeout
    loop do
      build_resource, prerelease_version = exact_build(app.fetch("id"), version, build)
      detail = fetch(build_detail_url(build_resource.fetch("id"))).fetch("data")
      attributes = build_resource.fetch("attributes")
      detail_attributes = detail.fetch("attributes")
      state = classify(attributes, detail_attributes)

      if state == :accepted
        return {
          "bundle_id" => bundle_id,
          "version" => prerelease_version,
          "build" => attributes.fetch("version"),
          "app_id" => app.fetch("id"),
          "build_id" => build_resource.fetch("id"),
          "processing_state" => attributes.fetch("processingState"),
          "expired" => attributes.fetch("expired"),
          "uses_non_exempt_encryption" => attributes.fetch("usesNonExemptEncryption"),
          "internal_build_state" => detail_attributes.fetch("internalBuildState"),
          "external_build_state" => detail_attributes["externalBuildState"],
          "auto_notify_enabled" => detail_attributes["autoNotifyEnabled"],
          "testflight_visible" => true,
          "uploaded_date" => attributes["uploadedDate"],
          "queried_at_utc" => @clock.call.iso8601,
          "response_refs" => @response_refs.sort_by { |entry| entry.fetch("sha256") }
        }
      end

      raise "ASC build is blocked: #{state}" if state.to_s.start_with?("blocked_")
      raise "Timed out waiting for exact TestFlight build" if @clock.call >= deadline
      @sleeper.call(poll_interval)
    end
  end

  private

  def apps_url(bundle_id)
    query("/v1/apps", {
      "filter[bundleId]" => bundle_id,
      "fields[apps]" => "bundleId",
      "limit" => "200"
    })
  end

  def builds_url(app_id, build)
    query("/v1/builds", {
      "filter[app]" => app_id,
      "filter[version]" => build,
      "include" => "preReleaseVersion",
      "fields[builds]" => "version,processingState,uploadedDate,expired,usesNonExemptEncryption,preReleaseVersion",
      "fields[preReleaseVersions]" => "version",
      "limit" => "200"
    })
  end

  def build_detail_url(build_id)
    query("/v1/builds/#{URI.encode_www_form_component(build_id)}/buildBetaDetail", {
      "fields[buildBetaDetails]" => "internalBuildState,externalBuildState,autoNotifyEnabled"
    })
  end

  def exact_build(app_id, expected_version, expected_build)
    documents = paginate(builds_url(app_id, expected_build), include_related: true)
    matches = documents.fetch(:data).filter_map do |resource|
      next unless resource.dig("attributes", "version") == expected_build
      relationship_id = resource.dig("relationships", "preReleaseVersion", "data", "id")
      prerelease = documents.fetch(:included).find do |entry|
        entry["type"] == "preReleaseVersions" && entry["id"] == relationship_id
      end
      next unless prerelease&.dig("attributes", "version") == expected_version
      [resource, prerelease.dig("attributes", "version")]
    end
    exactly_one!(matches, "build")
  end

  def classify(build_attributes, detail_attributes)
    return :blocked_processing_failed if build_attributes["processingState"] == "FAILED"
    return :pending_processing unless build_attributes["processingState"] == "VALID"
    return :blocked_expired if build_attributes["expired"] == true
    return :blocked_encryption_unknown unless [true, false].include?(build_attributes["usesNonExemptEncryption"])

    internal_state = detail_attributes["internalBuildState"]
    return :accepted if ACCEPTED_INTERNAL_STATES.include?(internal_state)
    return :blocked_internal_state if %w[EXPIRED REJECTED].include?(internal_state)
    :pending_internal_state
  end

  def paginate(url, include_related: false)
    data = []
    included = []
    next_url = url
    while next_url
      document = fetch(next_url)
      data.concat(document.fetch("data"))
      included.concat(document.fetch("included", [])) if include_related
      next_url = document.dig("links", "next")
    end
    include_related ? { data: data, included: included } : data
  end

  def fetch(url)
    document = @transport.get(url)
    canonical = canonical_json(document)
    digest = Digest::SHA256.hexdigest(canonical)
    path = @output_dir.join("asc-response-#{digest}.json")
    File.write(path, "#{canonical}\n", mode: "w", perm: 0o600) unless path.exist?
    @response_refs << { "sha256" => digest, "file" => path.basename.to_s }
    document
  end

  def query(path, parameters)
    uri = URI.join(ASC_BASE_URL, path)
    uri.query = URI.encode_www_form(parameters)
    uri.to_s
  end

  def exactly_one!(values, label)
    raise "Expected exactly one #{label}, found #{values.length}" unless values.length == 1
    values.first
  end

  def canonical_json(value)
    JSON.generate(canonicalize(value))
  end

  def canonicalize(value)
    case value
    when Hash
      value.keys.sort.each_with_object({}) { |key, result| result[key] = canonicalize(value.fetch(key)) }
    when Array
      value.map { |entry| canonicalize(entry) }
    else
      value
    end
  end
end

def parse_options(argv)
  options = {}
  parser = OptionParser.new do |opts|
    opts.on("--bundle-id VALUE") { |value| options[:bundle_id] = value }
    opts.on("--version VALUE") { |value| options[:version] = value }
    opts.on("--build VALUE") { |value| options[:build] = value }
    opts.on("--output VALUE") { |value| options[:output] = value }
  end
  parser.parse!(argv)
  raise "Unexpected arguments" unless argv.empty?
  %i[bundle_id version build output].each { |key| raise "Missing --#{key.to_s.tr('_', '-')}" if options[key].to_s.empty? }
  raise "Bundle ID must be #{DEV_BUNDLE_ID}" unless options[:bundle_id] == DEV_BUNDLE_ID
  output = Pathname.new(options[:output])
  raise "Output path must be absolute" unless output.absolute?
  raise "Output parent must exist" unless output.parent.directory?
  options.merge(output: output)
end

def build_token!
  require "dotenv"
  require "spaceship"
  ios_root = Pathname.new(__dir__).join("../../parentodo-ios").expand_path
  Dotenv.overload(ios_root.join(".env")) if ios_root.join(".env").file?
  key_id = ENV.fetch("APP_STORE_CONNECT_API_KEY_ID")
  issuer_id = ENV.fetch("APP_STORE_CONNECT_ISSUER_ID")
  key = ENV.fetch("APP_STORE_CONNECT_API_KEY_CONTENT")
  Spaceship::ConnectAPI::Token.create(key_id: key_id, issuer_id: issuer_id, key: key, duration: 1_200, in_house: false)
end

if $PROGRAM_NAME == __FILE__
  begin
    options = parse_options(ARGV)
    token = build_token!
    verifier = TestFlightDevBuildVerifier.new(
      transport: GetOnlyAscTransport.new(token: token),
      output_dir: options.fetch(:output).parent
    )
    receipt = verifier.verify(
      bundle_id: options.fetch(:bundle_id),
      version: options.fetch(:version),
      build: options.fetch(:build)
    )
    output = options.fetch(:output)
    temporary = Pathname.new("#{output}.tmp-#{Process.pid}")
    File.write(temporary, "#{JSON.pretty_generate(receipt)}\n", mode: "w", perm: 0o600)
    File.rename(temporary, output)
  rescue StandardError => error
    warn("TestFlight verification failed: #{error.message}")
    exit(1)
  ensure
    File.delete(temporary) if defined?(temporary) && temporary.exist?
  end
end
