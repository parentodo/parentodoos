#!/usr/bin/env ruby

require "digest"
require "fileutils"
require "json"
require "open3"
require "pathname"
require "securerandom"
require "time"

module ReleaseVerificationRunner
  SHA_PATTERN = /\A[0-9a-f]{40}\z/
  SHA256_PATTERN = /\A[0-9a-f]{64}\z/
  UTC_TIMESTAMP_PATTERN = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z\z/
  VALID_GATES = %w[strict_lint architecture test_only debug_build release_build local_build].freeze
  COVERAGE_SUMMARY_FILE = "parentodo-ios/build/test_output/coverage-summary.json"
  PROCESS_GROUP_TERM_TIMEOUT_SECONDS = 2.0
  PROCESS_GROUP_KILL_TIMEOUT_SECONDS = 2.0
  PROCESS_GROUP_POLL_INTERVAL_SECONDS = 0.05

  class DuplicateJsonKey < StandardError; end

  class StrictObject < Hash
    def []=(key, value)
      raise DuplicateJsonKey, "Duplicate JSON key: #{key}" if key?(key)

      super
    end
  end

  module_function

  def run!(argv:, env: ENV, repo_root: Dir.pwd)
    gate, command = parse_arguments!(argv)
    context = context!(repo_root: repo_root, env: env)
    verify_release_state!(context)

    log_path = context.fetch(:evidence_dir).join("#{gate}.log")
    receipt_path = context.fetch(:evidence_dir).join("#{gate}.receipt.json")
    reject_existing_output!(log_path, "verification log")
    reject_existing_output!(receipt_path, "verification receipt")

    started_at_utc = utc_timestamp
    started_at_sha = current_head!(context)
    status = execute_to_log!(command, log_path)
    raise "Verification command failed for #{gate}" unless status.success?

    completed_at_sha = current_head!(context)
    expected_sha = context.fetch(:expected_sha)
    raise "HEAD changed during #{gate}" unless started_at_sha == expected_sha && completed_at_sha == expected_sha

    payload = {
      "schema_version" => 1,
      "gate" => gate,
      "status" => "passed",
      "expected_release_sha" => expected_sha,
      "started_at_sha" => started_at_sha,
      "completed_at_sha" => completed_at_sha,
      "command" => command,
      "artifact_path" => log_path.to_s,
      "artifact_sha256" => Digest::SHA256.file(log_path).hexdigest,
      "started_at_utc" => started_at_utc,
      "completed_at_utc" => utc_timestamp
    }
    payload["coverage_percent"] = coverage_percent!(context) if gate == "local_build"

    validate_receipt_payload!(payload, gate: gate, context: context)
    atomic_json_write!(receipt_path, payload)
    receipt_path
  end

  def parse_arguments!(argv)
    raise "Expected --gate GATE -- COMMAND" unless argv.length >= 4
    raise "Expected --gate" unless argv[0] == "--gate"

    gate = argv[1]
    raise "Unknown verification gate: #{gate}" unless VALID_GATES.include?(gate)
    raise "Expected -- separator" unless argv[2] == "--"

    command = argv[3..]
    raise "Verification command must not be empty" if command.empty? || command.any? { |argument| !argument.is_a?(String) || argument.empty? }

    [gate, command]
  end

  def context!(repo_root:, env:)
    root = Pathname.new(repo_root).realpath
    raise "Repository root does not exist" unless root.directory?

    expected_sha = env.fetch("EXPECTED_RELEASE_SHA", "")
    raise "EXPECTED_RELEASE_SHA must be a lowercase 40-character SHA" unless SHA_PATTERN.match?(expected_sha)

    raw_evidence_dir = env.fetch("RELEASE_EVIDENCE_DIR", "")
    evidence_path = Pathname.new(raw_evidence_dir)
    raise "RELEASE_EVIDENCE_DIR must be absolute" unless evidence_path.absolute?
    raise "RELEASE_EVIDENCE_DIR must exist" unless evidence_path.directory?
    raise "RELEASE_EVIDENCE_DIR must not be a symlink" if evidence_path.symlink?

    evidence_dir = evidence_path.realpath
    ensure_no_symlink_components!(evidence_dir)
    raise "RELEASE_EVIDENCE_DIR must be outside the repository" if contained_path?(root, evidence_dir)
    raise "RELEASE_EVIDENCE_DIR must have mode 0700" unless file_mode(evidence_dir) == 0o700

    {
      root: root,
      expected_sha: expected_sha,
      evidence_dir: evidence_dir
    }
  rescue Errno::ENOENT, Errno::ENOTDIR => error
    raise "Invalid release path: #{error.message}"
  end

  def verify_release_state!(context)
    root = context.fetch(:root).to_s
    branch = git!(root, "branch", "--show-current").strip
    raise "Release verification requires dev/build (current: #{branch.empty? ? "detached" : branch})" unless branch == "dev/build"

    status = git!(root, "status", "--porcelain", "--untracked-files=all")
    raise "Working tree must be clean before release verification" unless status.empty?

    raise "HEAD does not match EXPECTED_RELEASE_SHA" unless current_head!(context) == context.fetch(:expected_sha)
  end

  def current_head!(context)
    git!(context.fetch(:root).to_s, "rev-parse", "HEAD").strip
  end

  def execute_to_log!(command, log_path)
    status = nil
    process_group = nil

    File.open(log_path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |log|
      begin
        process_id = Process.spawn(*command, in: File::NULL, out: log, err: log, pgroup: true)
        process_group = process_id
        _waited_process_id, status = Process.wait2(process_id)
      ensure
        terminate_process_group!(process_group) if process_group
        log.flush
        log.fsync
      end
    end

    status
  end

  def terminate_process_group!(process_group)
    return unless process_group_alive?(process_group)

    signal_process_group!("TERM", process_group)
    return if wait_for_process_group_exit(process_group, PROCESS_GROUP_TERM_TIMEOUT_SECONDS)

    signal_process_group!("KILL", process_group)
    return if wait_for_process_group_exit(process_group, PROCESS_GROUP_KILL_TIMEOUT_SECONDS)

    raise "Verification command process group #{process_group} did not terminate"
  end

  def signal_process_group!(signal, process_group)
    Process.kill(signal, -process_group)
  rescue Errno::ESRCH
    nil
  end

  def wait_for_process_group_exit(process_group, timeout_seconds)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout_seconds

    loop do
      return true unless process_group_alive?(process_group)
      return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      sleep PROCESS_GROUP_POLL_INTERVAL_SECONDS
    end
  end

  def process_group_alive?(process_group)
    Process.kill(0, -process_group)
    true
  rescue Errno::ESRCH
    false
  rescue Errno::EPERM
    true
  end

  def coverage_percent!(context)
    summary_path = context.fetch(:root).join(COVERAGE_SUMMARY_FILE)
    ensure_regular_file!(summary_path, "coverage summary", required_mode: 0o600)
    summary = parse_json!(summary_path, "coverage summary")
    exact_keys!(summary, %w[schema_version coverage_percent minimum_percent unit_xcresult integration_xcresult status], "coverage summary")
    raise "coverage summary schema_version must be integer 1" unless summary["schema_version"].is_a?(Integer) && summary["schema_version"] == 1
    raise "coverage summary status must be passed" unless summary["status"] == "passed"

    coverage = finite_number!(summary["coverage_percent"], "coverage summary coverage_percent")
    minimum = finite_number!(summary["minimum_percent"], "coverage summary minimum_percent")
    raise "coverage summary coverage_percent must be between 0 and 100" unless coverage.between?(0, 100)
    raise "coverage summary minimum_percent must be between 0 and 100" unless minimum.between?(0, 100)
    raise "coverage summary coverage_percent must be at least 80" unless coverage >= 80

    canonical_existing_path!(summary["unit_xcresult"], "coverage summary unit_xcresult")
    canonical_existing_path!(summary["integration_xcresult"], "coverage summary integration_xcresult")
    coverage
  end

  def validate_receipt_payload!(payload, gate:, context:)
    expected_keys = %w[schema_version gate status expected_release_sha started_at_sha completed_at_sha command artifact_path artifact_sha256 started_at_utc completed_at_utc]
    expected_keys << "coverage_percent" if gate == "local_build"
    exact_keys!(payload, expected_keys, "#{gate} receipt")

    raise "#{gate} receipt schema_version must be integer 1" unless payload["schema_version"].is_a?(Integer) && payload["schema_version"] == 1
    raise "#{gate} receipt gate mismatch" unless payload["gate"] == gate
    raise "#{gate} receipt status must be passed" unless payload["status"] == "passed"
    expected_sha = context.fetch(:expected_sha)
    %w[expected_release_sha started_at_sha completed_at_sha].each do |key|
      raise "#{gate} receipt #{key} must match EXPECTED_RELEASE_SHA" unless payload[key] == expected_sha && SHA_PATTERN.match?(payload[key])
    end
    validate_command!(payload["command"], "#{gate} receipt command")
    validate_utc_timestamp!(payload["started_at_utc"], "#{gate} receipt started_at_utc")
    validate_utc_timestamp!(payload["completed_at_utc"], "#{gate} receipt completed_at_utc")
    raise "#{gate} receipt artifact_sha256 must be lowercase SHA-256" unless SHA256_PATTERN.match?(payload["artifact_sha256"])

    artifact = regular_evidence_file!(context, payload["artifact_path"], "#{gate} receipt artifact")
    digest = Digest::SHA256.file(artifact).hexdigest
    raise "#{gate} receipt artifact digest mismatch" unless digest == payload["artifact_sha256"]

    if gate == "local_build"
      coverage = finite_number!(payload["coverage_percent"], "local_build receipt coverage_percent")
      raise "local_build receipt coverage_percent must be between 80 and 100" unless coverage.between?(80, 100)
    end
  end

  def parse_json!(path, label)
    JSON.parse(path.read, object_class: StrictObject, allow_nan: false)
  rescue JSON::ParserError, DuplicateJsonKey => error
    raise "Invalid #{label} JSON: #{error.message}"
  end

  def exact_keys!(value, expected, label)
    raise "#{label} must be an object" unless value.is_a?(Hash)
    raise "#{label} has unexpected schema" unless value.keys.sort == expected.sort
  end

  def validate_command!(value, label)
    raise "#{label} must be a non-empty string array" unless value.is_a?(Array) && !value.empty? && value.all? { |argument| argument.is_a?(String) && !argument.empty? }
  end

  def finite_number!(value, label)
    raise "#{label} must be numeric" unless value.is_a?(Numeric)
    raise "#{label} must be finite" unless value.finite?

    value
  end

  def validate_utc_timestamp!(value, label)
    raise "#{label} must be an RFC3339 UTC timestamp" unless value.is_a?(String) && UTC_TIMESTAMP_PATTERN.match?(value)

    parsed = Time.iso8601(value)
    raise "#{label} must be UTC" unless parsed.utc?
  rescue ArgumentError
    raise "#{label} must be an RFC3339 UTC timestamp"
  end

  def regular_evidence_file!(context, raw_path, label)
    raise "#{label} must be a string path" unless raw_path.is_a?(String)
    path = Pathname.new(raw_path)
    raise "#{label} must be an absolute path" unless path.absolute?

    clean_path = path.cleanpath
    raise "#{label} escapes RELEASE_EVIDENCE_DIR" unless contained_path?(context.fetch(:evidence_dir), clean_path)
    ensure_regular_file!(clean_path, label, required_mode: 0o600)
    real_path = clean_path.realpath
    raise "#{label} escapes RELEASE_EVIDENCE_DIR" unless contained_path?(context.fetch(:evidence_dir), real_path)
    raise "#{label} must be canonical" unless real_path == clean_path

    real_path
  rescue Errno::ENOENT, Errno::ENOTDIR => error
    raise "Invalid #{label} path: #{error.message}"
  end

  def canonical_existing_path!(raw_path, label)
    raise "#{label} must be a string path" unless raw_path.is_a?(String)
    path = Pathname.new(raw_path)
    raise "#{label} must be an absolute path" unless path.absolute?

    clean_path = path.cleanpath
    ensure_no_symlink_components!(clean_path)
    stat = File.lstat(clean_path)
    raise "#{label} must not be a symlink" if stat.symlink?
    raise "#{label} must exist as a regular file or directory" unless stat.file? || stat.directory?
    real_path = clean_path.realpath
    raise "#{label} must be canonical" unless real_path == clean_path

    real_path
  rescue Errno::ENOENT, Errno::ENOTDIR => error
    raise "Invalid #{label} path: #{error.message}"
  end

  def ensure_regular_file!(path, label, required_mode: nil)
    ensure_no_symlink_components!(path)
    stat = File.lstat(path)
    raise "#{label} must not be a symlink" if stat.symlink?
    raise "#{label} must be a regular file" unless stat.file?
    raise "#{label} must have mode %04o" % required_mode unless required_mode.nil? || (stat.mode & 0o777) == required_mode
  end

  def ensure_no_symlink_components!(path)
    current = Pathname.new("/")
    path.each_filename do |component|
      current = current.join(component)
      raise "Path contains symlink component: #{current}" if File.lstat(current).symlink?
    end
  end

  def contained_path?(directory, candidate)
    base = directory.to_s
    value = candidate.to_s
    value == base || value.start_with?("#{base}/")
  end

  def reject_existing_output!(path, label)
    raise "Refusing to overwrite existing #{label}: #{path}" if File.exist?(path) || File.symlink?(path)
  end

  def file_mode(path)
    File.stat(path).mode & 0o777
  end

  def atomic_json_write!(path, payload)
    temporary = path.dirname.join(".#{path.basename}.tmp-#{Process.pid}-#{SecureRandom.hex(8)}")
    File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
      file.write("#{JSON.generate(payload)}\n")
      file.flush
      file.fsync
    end
    File.rename(temporary, path)
    File.open(path.dirname) { |directory| directory.fsync }
  ensure
    FileUtils.rm_f(temporary) if defined?(temporary) && temporary
  end

  def utc_timestamp
    Time.now.utc.iso8601(6)
  end

  def git!(root, *args)
    stdout, stderr, status = Open3.capture3("git", "-C", root, *args)
    raise "git #{args.join(" ")} failed: #{stderr.strip}" unless status.success?

    stdout
  end
end

begin
  ReleaseVerificationRunner.run!(argv: ARGV)
rescue StandardError => error
  warn "[run-release-verification] ERROR: #{error.message}"
  exit 1
end
