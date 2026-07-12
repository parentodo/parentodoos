require "json"
require "fileutils"
require "minitest/autorun"
require "tmpdir"
require_relative "verify-testflight-dev-build"

class FakeAscTransport
  attr_reader :urls

  def initialize(responses)
    @responses = responses
    @urls = []
  end

  def get(url)
    @urls << url
    key = if url.include?("/v1/apps?")
            :apps
          elsif url.include?("/buildBetaDetail?")
            :detail
          elsif url.include?("/v1/builds?")
            :builds
          else
            raise "Unexpected URL: #{url}"
          end
    response = @responses.fetch(key)
    response = response.shift if response.is_a?(Array)
    Marshal.load(Marshal.dump(response))
  end
end

class TestFlightDevBuildVerifierTest < Minitest::Test
  def setup
    @tmp = Dir.mktmpdir("asc-verifier")
    @now = Time.utc(2026, 7, 12, 0, 0, 0)
  end

  def teardown
    FileUtils.remove_entry(@tmp)
  end

  def test_exact_dev_build_emits_canonical_receipt
    transport = FakeAscTransport.new(success_responses)
    verifier = verifier(transport)
    receipt = verifier.verify(bundle_id: DEV_BUNDLE_ID, version: "1.0.0", build: "75")

    assert_equal DEV_BUNDLE_ID, receipt.fetch("bundle_id")
    assert_equal "1.0.0", receipt.fetch("version")
    assert_equal "75", receipt.fetch("build")
    assert_equal "READY_FOR_BETA_TESTING", receipt.fetch("internal_build_state")
    assert receipt.fetch("testflight_visible")
    assert receipt.fetch("response_refs").all? { |entry| entry.fetch("sha256").match?(/\A[0-9a-f]{64}\z/) }
    assert transport.urls.all? { |url| url.start_with?(ASC_BASE_URL) }
  end

  def test_rejects_non_dev_bundle
    assert_raises(RuntimeError) do
      verifier(FakeAscTransport.new(success_responses)).verify(bundle_id: "com.example.prod", version: "1", build: "1")
    end
  end

  def test_polls_pending_processing_then_accepts
    pending = success_responses[:builds]
    pending = Marshal.load(Marshal.dump(pending))
    pending.fetch("data").first.fetch("attributes")["processingState"] = "PROCESSING"
    responses = success_responses.merge(builds: [pending, success_responses[:builds]])
    sleeps = []
    transport = FakeAscTransport.new(responses)
    verifier = TestFlightDevBuildVerifier.new(
      transport: transport,
      output_dir: @tmp,
      sleeper: ->(seconds) { sleeps << seconds; @now += seconds },
      clock: -> { @now }
    )
    verifier.verify(bundle_id: DEV_BUNDLE_ID, version: "1.0.0", build: "75", poll_interval: 30, timeout: 60)
    assert_equal [30], sleeps
  end

  def test_rejects_failed_expired_encryption_unknown_and_bad_internal_state
    failed = success_responses
    failed[:builds].fetch("data").first.fetch("attributes")["processingState"] = "FAILED"
    assert_raises(RuntimeError) { verifier(FakeAscTransport.new(failed)).verify(bundle_id: DEV_BUNDLE_ID, version: "1.0.0", build: "75") }

    expired = success_responses
    expired[:builds].fetch("data").first.fetch("attributes")["expired"] = true
    assert_raises(RuntimeError) { verifier(FakeAscTransport.new(expired)).verify(bundle_id: DEV_BUNDLE_ID, version: "1.0.0", build: "75") }

    unknown = success_responses
    unknown[:builds].fetch("data").first.fetch("attributes")["usesNonExemptEncryption"] = nil
    assert_raises(RuntimeError) { verifier(FakeAscTransport.new(unknown)).verify(bundle_id: DEV_BUNDLE_ID, version: "1.0.0", build: "75") }

    rejected = success_responses
    rejected[:detail].fetch("data").fetch("attributes")["internalBuildState"] = "REJECTED"
    assert_raises(RuntimeError) { verifier(FakeAscTransport.new(rejected)).verify(bundle_id: DEV_BUNDLE_ID, version: "1.0.0", build: "75") }
  end

  def test_rejects_duplicate_or_mismatched_build
    duplicate = success_responses
    duplicate[:builds].fetch("data") << Marshal.load(Marshal.dump(duplicate[:builds].fetch("data").first))
    assert_raises(RuntimeError) { verifier(FakeAscTransport.new(duplicate)).verify(bundle_id: DEV_BUNDLE_ID, version: "1.0.0", build: "75") }

    mismatch = success_responses
    mismatch[:builds].fetch("included").first.fetch("attributes")["version"] = "2.0.0"
    assert_raises(RuntimeError) { verifier(FakeAscTransport.new(mismatch)).verify(bundle_id: DEV_BUNDLE_ID, version: "1.0.0", build: "75") }
  end

  def test_argument_parser_requires_absolute_output_and_exact_bundle
    assert_raises(RuntimeError) do
      parse_options(%w[--bundle-id com.2pac.parentodo.prod --version 1 --build 2 --output relative.json])
    end
    args = ["--bundle-id", DEV_BUNDLE_ID, "--version", "1", "--build", "2", "--output", File.join(@tmp, "receipt.json")]
    assert_equal DEV_BUNDLE_ID, parse_options(args).fetch(:bundle_id)
  end

  def test_transport_rejects_non_get_before_send
    token = Struct.new(:text).new("secret")
    transport = GetOnlyAscTransport.new(token: token)
    assert_raises(RuntimeError) { transport.request("POST", "https://api.appstoreconnect.apple.com/v1/builds") }
  end

  private

  def verifier(transport)
    TestFlightDevBuildVerifier.new(transport: transport, output_dir: @tmp, sleeper: ->(_seconds) {}, clock: -> { @now })
  end

  def success_responses
    {
      apps: {
        "data" => [{ "type" => "apps", "id" => "app-1", "attributes" => { "bundleId" => DEV_BUNDLE_ID } }],
        "links" => { "next" => nil }
      },
      builds: {
        "data" => [{
          "type" => "builds",
          "id" => "build-1",
          "attributes" => {
            "version" => "75",
            "processingState" => "VALID",
            "uploadedDate" => "2026-07-12T00:00:00Z",
            "expired" => false,
            "usesNonExemptEncryption" => false
          },
          "relationships" => { "preReleaseVersion" => { "data" => { "type" => "preReleaseVersions", "id" => "pre-1" } } }
        }],
        "included" => [{ "type" => "preReleaseVersions", "id" => "pre-1", "attributes" => { "version" => "1.0.0" } }],
        "links" => { "next" => nil }
      },
      detail: {
        "data" => {
          "type" => "buildBetaDetails",
          "id" => "detail-1",
          "attributes" => {
            "internalBuildState" => "READY_FOR_BETA_TESTING",
            "externalBuildState" => "READY_FOR_BETA_TESTING",
            "autoNotifyEnabled" => false
          }
        }
      }
    }
  end
end
