require "digest"
require "fileutils"
require "json"
require "open3"
require "pathname"
require "time"

module FamilyCreateReleaseCheckpoint
  SHA_PATTERN = /\A[0-9a-f]{40}\z/
  VERSION_PATTERN = /(CURRENT_PROJECT_VERSION = )([0-9]+)(;)/
  GATE_FILE = "release-gate.json"

  module_function

  def validate_entry!(repo_root:, env: ENV)
    context = context!(repo_root: repo_root, env: env)
    verify_head_and_tree!(context)

    gate_path = context.fetch(:evidence_dir).join(GATE_FILE)
    raise "Missing pre-release gate: #{gate_path}" unless gate_path.file?

    gate = JSON.parse(gate_path.read)
    expected_gate = {
      "expected_release_sha" => context.fetch(:expected_sha),
      "project_yml_sha256" => context.fetch(:project_yml_sha256)
    }
    expected_gate.each do |key, value|
      raise "Pre-release gate #{key} mismatch" unless gate[key] == value
    end

    write_json(context, "fastlane-entry.json", {
      expected_release_sha: context.fetch(:expected_sha),
      project_yml_sha256: context.fetch(:project_yml_sha256),
      checked_at_utc: Time.now.utc.iso8601
    })
    context
  end

  def after_xcodegen!(repo_root:, env: ENV)
    context = validate_entry!(repo_root: repo_root, env: env)
    bytes = read_project!(context)
    versions = extract_versions!(bytes)
    snapshot_path = context.fetch(:evidence_dir).join("pbxproj-after-xcodegen.pbxproj")
    File.binwrite(snapshot_path, bytes)
    File.write("#{snapshot_path}.sha256", "#{Digest::SHA256.hexdigest(bytes)}  #{snapshot_path.basename}\n")
    write_json(context, "fastlane-after-xcodegen.json", {
      expected_release_sha: context.fetch(:expected_sha),
      project_yml_sha256: context.fetch(:project_yml_sha256),
      pbxproj_sha256: Digest::SHA256.hexdigest(bytes),
      current_project_versions: versions,
      checked_at_utc: Time.now.utc.iso8601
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
    root = Pathname.new(repo_root).expand_path
    raise "Repository root does not exist" unless root.directory?

    expected_sha = env.fetch("EXPECTED_RELEASE_SHA", "")
    raise "EXPECTED_RELEASE_SHA must be a lowercase 40-character SHA" unless SHA_PATTERN.match?(expected_sha)

    raw_evidence_dir = env.fetch("RELEASE_EVIDENCE_DIR", "")
    evidence_dir = Pathname.new(raw_evidence_dir)
    raise "RELEASE_EVIDENCE_DIR must be absolute" unless evidence_dir.absolute?
    raise "RELEASE_EVIDENCE_DIR must exist" unless evidence_dir.directory?
    raise "RELEASE_EVIDENCE_DIR must not be a symlink" if evidence_dir.symlink?
    mode = evidence_dir.stat.mode & 0o777
    raise "RELEASE_EVIDENCE_DIR must have mode 0700" unless mode == 0o700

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
  end

  def verify_head_and_tree!(context)
    root = context.fetch(:root).to_s
    head = git!(root, "rev-parse", "HEAD").strip
    raise "HEAD does not match EXPECTED_RELEASE_SHA" unless head == context.fetch(:expected_sha)

    tracked_status = git!(root, "status", "--porcelain", "--untracked-files=no")
    raise "Tracked worktree is not clean" unless tracked_status.empty?
  end

  def verify_increment!(repo_root:, env:, evidence_name:)
    context = validate_entry!(repo_root: repo_root, env: env)
    baseline_path = context.fetch(:evidence_dir).join("pbxproj-after-xcodegen.pbxproj")
    raise "Missing after-xcodegen pbxproj snapshot" unless baseline_path.file?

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
    File.binwrite(snapshot_path, after)
    write_json(context, evidence_name, {
      expected_release_sha: context.fetch(:expected_sha),
      project_yml_sha256: context.fetch(:project_yml_sha256),
      baseline_pbxproj_sha256: Digest::SHA256.hexdigest(before),
      current_pbxproj_sha256: Digest::SHA256.hexdigest(after),
      previous_versions: before_versions,
      current_versions: after_versions,
      checked_at_utc: Time.now.utc.iso8601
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

  def write_json(context, name, payload)
    path = context.fetch(:evidence_dir).join(name)
    temporary = Pathname.new("#{path}.tmp-#{Process.pid}")
    File.write(temporary, "#{JSON.pretty_generate(payload)}\n", mode: "w", perm: 0o600)
    File.rename(temporary, path)
  ensure
    FileUtils.rm_f(temporary) if defined?(temporary)
  end

  def git!(root, *args)
    stdout, stderr, status = Open3.capture3("git", "-C", root, *args)
    raise "git #{args.join(' ')} failed: #{stderr.strip}" unless status.success?
    stdout
  end
end
