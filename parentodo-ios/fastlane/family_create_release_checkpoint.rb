require "digest"
require "fileutils"
require "json"
require "open3"
require "pathname"
require "securerandom"
require "time"

module FamilyCreateReleaseCheckpoint
  SHA_PATTERN = /\A[0-9a-f]{40}\z/
  SHA256_PATTERN = /\A[0-9a-f]{64}\z/
  UTC_TIMESTAMP_PATTERN = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z\z/
  VERSION_PATTERN = /(CURRENT_PROJECT_VERSION = )([0-9]+)(;)/
  GATE_FILE = "release-gate.json"
  MANIFEST_FILE = "verification-manifest.json"
  VALID_GATES = %w[strict_lint architecture local_build app_build].freeze

  class DuplicateJsonKey < StandardError; end

  class StrictObject < Hash
    def []=(key, value)
      raise DuplicateJsonKey, "Duplicate JSON key: #{key}" if key?(key)

      super
    end
  end

  module_function

  def prepare_gate!(repo_root:, env: ENV)
    context = context!(repo_root: repo_root, env: env)
    verify_release_state!(context)

    receipts = load_and_validate_receipts!(context)
    manifest = manifest_payload(context, receipts)
    validate_manifest_payload!(manifest, context)

    manifest_path = context.fetch(:evidence_dir).join(MANIFEST_FILE)
    gate_path = context.fetch(:evidence_dir).join(GATE_FILE)
    reject_existing_output!(manifest_path, "verification manifest")
    reject_existing_output!(gate_path, "release gate")
    atomic_json_write!(manifest_path, manifest)

    gate = {
      "schema_version" => 1,
      "expected_release_sha" => context.fetch(:expected_sha),
      "project_yml_sha256" => context.fetch(:project_yml_sha256),
      "created_at_utc" => utc_timestamp,
      "verification_manifest_sha256" => Digest::SHA256.file(manifest_path).hexdigest
    }
    validate_gate_payload!(gate, context)
    atomic_json_write!(gate_path, gate)
    gate_path
  end

  def validate_entry!(repo_root:, env: ENV)
    context = context!(repo_root: repo_root, env: env)
    verify_release_state!(context)

    gate_path = evidence_file!(context, context.fetch(:evidence_dir).join(GATE_FILE).to_s, "release gate")
    gate = parse_json!(gate_path, "release gate")
    validate_gate_payload!(gate, context)

    manifest_path = evidence_file!(context, context.fetch(:evidence_dir).join(MANIFEST_FILE).to_s, "verification manifest")
    manifest = parse_json!(manifest_path, "verification manifest")
    validate_manifest_payload!(manifest, context)
    raise "verification manifest digest mismatch" unless Digest::SHA256.file(manifest_path).hexdigest == gate.fetch("verification_manifest_sha256")

    receipts = load_and_validate_receipts!(context)
    VALID_GATES.each do |gate_name|
      raise "#{gate_name} receipt does not match verification manifest" unless manifest.fetch(gate_name) == manifest_receipt(receipts.fetch(gate_name))
    end
    raise "verification manifest coverage_percent does not match local_build receipt" unless manifest.fetch("coverage_percent") == receipts.fetch("local_build").fetch("coverage_percent")

    context
  end

  def after_xcodegen!(repo_root:, env: ENV)
    context = validate_entry!(repo_root: repo_root, env: env)
    bytes = read_project!(context)
    versions = extract_versions!(bytes)
    snapshot_path = context.fetch(:evidence_dir).join("pbxproj-after-xcodegen.pbxproj")
    atomic_bytes_write!(snapshot_path, bytes)
    atomic_bytes_write!(Pathname.new("#{snapshot_path}.sha256"), "#{Digest::SHA256.hexdigest(bytes)}  #{snapshot_path.basename}\n")
    write_json(context, "fastlane-after-xcodegen.json", {
      "expected_release_sha" => context.fetch(:expected_sha),
      "project_yml_sha256" => context.fetch(:project_yml_sha256),
      "pbxproj_sha256" => Digest::SHA256.hexdigest(bytes),
      "current_project_versions" => versions,
      "checked_at_utc" => utc_timestamp
    })
    context
  end

  def after_increment!(repo_root:, env: ENV)
    verify_increment!(repo_root: repo_root, env: env, evidence_name: "fastlane-after-increment.json")
  end

  def post_lane!(repo_root:, env: ENV)
    verify_increment!(repo_root: repo_root, env: env, evidence_name: "fastlane-post-lane.json")
  end

  def context!(repo_root:, env:)
    root = Pathname.new(repo_root).realpath
    raise "Repository root does not exist" unless root.directory?

    expected_sha = env.fetch("EXPECTED_RELEASE_SHA", "")
    raise "EXPECTED_RELEASE_SHA must be a lowercase 40-character SHA" unless SHA_PATTERN.match?(expected_sha)

    evidence_input = Pathname.new(env.fetch("RELEASE_EVIDENCE_DIR", ""))
    raise "RELEASE_EVIDENCE_DIR must be absolute" unless evidence_input.absolute?
    raise "RELEASE_EVIDENCE_DIR must exist" unless evidence_input.directory?
    raise "RELEASE_EVIDENCE_DIR must not be a symlink" if evidence_input.symlink?

    evidence_dir = evidence_input.realpath
    ensure_no_symlink_components!(evidence_dir)
    raise "RELEASE_EVIDENCE_DIR must be outside the repository" if contained_path?(root, evidence_dir)
    raise "RELEASE_EVIDENCE_DIR must have mode 0700" unless file_mode(evidence_dir) == 0o700

    project_yml = root.join("parentodo-ios/project.yml")
    project_file = root.join("parentodo-ios/Parentodo.xcodeproj/project.pbxproj")
    raise "Missing project.yml" unless project_yml.file?

    {
      root: root,
      expected_sha: expected_sha,
      evidence_dir: evidence_dir,
      project_yml: project_yml,
      project_file: project_file,
      project_yml_sha256: Digest::SHA256.file(project_yml).hexdigest
    }
  rescue Errno::ENOENT, Errno::ENOTDIR => error
    raise "Invalid release path: #{error.message}"
  end

  def verify_release_state!(context)
    root = context.fetch(:root).to_s
    branch = git!(root, "branch", "--show-current").strip
    raise "Release gate requires dev/build (current: #{branch.empty? ? "detached" : branch})" unless branch == "dev/build"

    status = git!(root, "status", "--porcelain", "--untracked-files=all")
    raise "Working tree must be clean" unless status.empty?

    head = git!(root, "rev-parse", "HEAD").strip
    raise "HEAD does not match EXPECTED_RELEASE_SHA" unless head == context.fetch(:expected_sha)
  end

  def load_and_validate_receipts!(context)
    VALID_GATES.to_h do |gate_name|
      receipt_path = evidence_file!(context, context.fetch(:evidence_dir).join("#{gate_name}.receipt.json").to_s, "#{gate_name} receipt")
      receipt = parse_json!(receipt_path, "#{gate_name} receipt")
      validate_receipt_payload!(receipt, gate: gate_name, context: context)
      [gate_name, receipt]
    end
  end

  def manifest_payload(context, receipts)
    payload = {
      "schema_version" => 1,
      "expected_release_sha" => context.fetch(:expected_sha),
      "started_at_sha" => context.fetch(:expected_sha),
      "completed_at_sha" => context.fetch(:expected_sha)
    }
    VALID_GATES.each { |gate_name| payload[gate_name] = manifest_receipt(receipts.fetch(gate_name)) }
    payload["coverage_percent"] = receipts.fetch("local_build").fetch("coverage_percent")
    payload
  end

  def manifest_receipt(receipt)
    {
      "status" => receipt.fetch("status"),
      "command" => receipt.fetch("command"),
      "artifact_path" => receipt.fetch("artifact_path"),
      "artifact_sha256" => receipt.fetch("artifact_sha256")
    }
  end


  # A delta that touches only the harness, tests or docs leaves the app bytes unchanged, so a gate sealed at an
  # earlier commit stays valid for the current one (mirrors scripts/release/tf-deploy.sh).
  def app_bytes_unchanged?(from_sha, to_sha, repo_root)
    return false unless from_sha.is_a?(String) && from_sha != to_sha
    return false unless system("git", "-C", repo_root, "cat-file", "-e", "#{from_sha}^{commit}", out: File::NULL, err: File::NULL)
    out = IO.popen(["git", "-C", repo_root, "diff", "--name-only", "#{from_sha}..#{to_sha}", "--",
                    ":(exclude)scripts/**", ":(exclude).agents/**", ":(exclude).claude/**",
                    ":(exclude)docs/**", ":(exclude)parentodo-ios/fastlane/**", ":(exclude)parentodo-ios/ParentodoTests/**",
                    ":(exclude)parentodo-ios/ParentodoUITests/**", ":(exclude)*/AGENTS.md",
                    ":(exclude)*/CLAUDE.md"], &:read)
    out.strip.empty?
  end

  def validate_gate_payload!(payload, context)
    exact_keys!(payload, %w[schema_version expected_release_sha project_yml_sha256 created_at_utc verification_manifest_sha256], "release gate")
    raise "release gate schema_version must be integer 1" unless payload["schema_version"].is_a?(Integer) && payload["schema_version"] == 1
    raise "release gate expected_release_sha must be lowercase SHA" unless payload["expected_release_sha"].is_a?(String) && SHA_PATTERN.match?(payload["expected_release_sha"])
    expected_sha = context.fetch(:expected_sha)
    unless payload["expected_release_sha"] == expected_sha || app_bytes_unchanged?(payload["expected_release_sha"], expected_sha, context.fetch(:root).to_s)
      raise "release gate expected_release_sha mismatch"
    end
    validate_sha256!(payload["project_yml_sha256"], "release gate project_yml_sha256")
    raise "release gate project_yml_sha256 mismatch" unless payload["project_yml_sha256"] == context.fetch(:project_yml_sha256)
    validate_utc_timestamp!(payload["created_at_utc"], "release gate created_at_utc")
    validate_sha256!(payload["verification_manifest_sha256"], "release gate verification_manifest_sha256")
  end

  def validate_manifest_payload!(payload, context)
    expected_keys = %w[schema_version expected_release_sha started_at_sha completed_at_sha strict_lint architecture local_build app_build coverage_percent]
    exact_keys!(payload, expected_keys, "verification manifest")
    raise "verification manifest schema_version must be integer 1" unless payload["schema_version"].is_a?(Integer) && payload["schema_version"] == 1

    expected_sha = context.fetch(:expected_sha)
    %w[expected_release_sha started_at_sha completed_at_sha].each do |key|
      raise "verification manifest #{key} must be lowercase SHA" unless payload[key].is_a?(String) && SHA_PATTERN.match?(payload[key])
      unless payload[key] == expected_sha || app_bytes_unchanged?(payload[key], expected_sha, context.fetch(:root).to_s)
        raise "verification manifest #{key} mismatch"
      end
    end

    VALID_GATES.each { |gate_name| validate_manifest_receipt!(payload.fetch(gate_name), gate_name, context) }
    coverage = finite_number!(payload["coverage_percent"], "verification manifest coverage_percent")
    raise "verification manifest coverage_percent must be between 80 and 100" unless coverage.between?(80, 100)
  end

  def validate_manifest_receipt!(payload, gate_name, context)
    exact_keys!(payload, %w[status command artifact_path artifact_sha256], "verification manifest #{gate_name}")
    raise "verification manifest #{gate_name} status must be passed" unless payload["status"] == "passed"
    validate_command!(payload["command"], "verification manifest #{gate_name} command")
    artifact = evidence_file!(context, payload["artifact_path"], "verification manifest #{gate_name} artifact")
    validate_sha256!(payload["artifact_sha256"], "verification manifest #{gate_name} artifact_sha256")
    raise "verification manifest #{gate_name} artifact digest mismatch" unless Digest::SHA256.file(artifact).hexdigest == payload["artifact_sha256"]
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
      raise "#{gate} receipt #{key} must be lowercase SHA" unless payload[key].is_a?(String) && SHA_PATTERN.match?(payload[key])
      unless payload[key] == expected_sha || app_bytes_unchanged?(payload[key], expected_sha, context.fetch(:root).to_s)
        raise "#{gate} receipt #{key} mismatch"
      end
    end

    validate_command!(payload["command"], "#{gate} receipt command")
    artifact = evidence_file!(context, payload["artifact_path"], "#{gate} receipt artifact")
    validate_sha256!(payload["artifact_sha256"], "#{gate} receipt artifact_sha256")
    raise "#{gate} receipt artifact digest mismatch" unless Digest::SHA256.file(artifact).hexdigest == payload["artifact_sha256"]
    validate_utc_timestamp!(payload["started_at_utc"], "#{gate} receipt started_at_utc")
    validate_utc_timestamp!(payload["completed_at_utc"], "#{gate} receipt completed_at_utc")

    if gate == "local_build"
      coverage = finite_number!(payload["coverage_percent"], "local_build receipt coverage_percent")
      raise "local_build receipt coverage_percent must be between 80 and 100" unless coverage.between?(80, 100)
    end
  end

  def verify_increment!(repo_root:, env:, evidence_name:)
    context = validate_entry!(repo_root: repo_root, env: env)
    baseline_path = evidence_file!(context, context.fetch(:evidence_dir).join("pbxproj-after-xcodegen.pbxproj").to_s, "after-xcodegen pbxproj snapshot")

    before = File.binread(baseline_path)
    after = read_project!(context)
    before_versions = extract_versions!(before)
    after_versions = extract_versions!(after)
    raise "CURRENT_PROJECT_VERSION occurrence count changed" unless before_versions.length == after_versions.length
    raise "CURRENT_PROJECT_VERSION did not change" if before_versions == after_versions
    raise "CURRENT_PROJECT_VERSION values must be one consistent integer" unless after_versions.uniq.length == 1
    raise "Only CURRENT_PROJECT_VERSION integer replacements are allowed" unless normalize_versions(before) == normalize_versions(after)

    snapshot_name = evidence_name.sub(/\.json\z/, ".pbxproj")
    snapshot_path = context.fetch(:evidence_dir).join(snapshot_name)
    atomic_bytes_write!(snapshot_path, after)
    write_json(context, evidence_name, {
      "expected_release_sha" => context.fetch(:expected_sha),
      "project_yml_sha256" => context.fetch(:project_yml_sha256),
      "baseline_pbxproj_sha256" => Digest::SHA256.hexdigest(before),
      "current_pbxproj_sha256" => Digest::SHA256.hexdigest(after),
      "previous_versions" => before_versions,
      "current_versions" => after_versions,
      "checked_at_utc" => utc_timestamp
    })
    context
  end

  def read_project!(context)
    project_file = context.fetch(:project_file)
    raise "Missing generated project.pbxproj" unless project_file.file?

    File.binread(project_file)
  end

  def extract_versions!(bytes)
    versions = bytes.scan(VERSION_PATTERN).map { |match| Integer(match[1], 10) }
    raise "No CURRENT_PROJECT_VERSION values found" if versions.empty?

    versions
  end

  def normalize_versions(bytes)
    bytes.gsub(VERSION_PATTERN, "\\1<BUILD_NUMBER>\\3")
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

  def validate_sha256!(value, label)
    raise "#{label} must be a lowercase SHA-256" unless value.is_a?(String) && SHA256_PATTERN.match?(value)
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

  def evidence_file!(context, raw_path, label)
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

  def ensure_regular_file!(path, label, required_mode: nil)
    ensure_no_symlink_components!(path)
    stat = File.lstat(path)
    raise "#{label} must not be a symlink" if stat.symlink?
    raise "#{label} must be a regular file" unless stat.file?
    raise "#{label} must have mode %04o" % required_mode unless required_mode.nil? || file_mode(path) == required_mode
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

  def write_json(context, name, payload)
    atomic_json_write!(context.fetch(:evidence_dir).join(name), payload)
  end

  def atomic_json_write!(path, payload)
    atomic_bytes_write!(path, "#{JSON.generate(payload)}\n")
  end

  def atomic_bytes_write!(path, bytes)
    temporary = path.dirname.join(".#{path.basename}.tmp-#{Process.pid}-#{SecureRandom.hex(8)}")
    File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
      file.binmode
      file.write(bytes)
      file.flush
      file.fsync
    end
    File.rename(temporary, path)
    File.open(path.dirname) { |directory| directory.fsync }
  ensure
    FileUtils.rm_f(temporary) if defined?(temporary) && temporary
  end

  def file_mode(path)
    File.stat(path).mode & 0o777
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
