require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"
require_relative "family_create_release_checkpoint"

class FamilyCreateReleaseCheckpointTest < Minitest::Test
  def setup
    @tmp = Dir.mktmpdir("family-release-checkpoint")
    @root = File.join(@tmp, "repo")
    @evidence = File.join(@tmp, "evidence")
    FileUtils.mkdir_p(File.join(@root, "parentodo-ios/Parentodo.xcodeproj"))
    FileUtils.mkdir_p(@evidence, mode: 0o700)
    File.write(File.join(@root, "parentodo-ios/project.yml"), "name: Parentodo\n")
    File.write(project_file, pbxproj(1))
    run_git("init", "-q")
    run_git("config", "user.email", "test@example.com")
    run_git("config", "user.name", "Test")
    run_git("add", "parentodo-ios/project.yml")
    run_git("commit", "-qm", "initial")
    @sha = run_git("rev-parse", "HEAD").strip
    write_gate
    @env = {
      "EXPECTED_RELEASE_SHA" => @sha,
      "RELEASE_EVIDENCE_DIR" => @evidence
    }
  end

  def teardown
    FileUtils.remove_entry(@tmp)
  end

  def test_entry_requires_valid_sha_and_evidence_directory
    assert_raises(RuntimeError) do
      FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env.merge("EXPECTED_RELEASE_SHA" => "bad"))
    end
    assert_raises(RuntimeError) do
      FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env.merge("RELEASE_EVIDENCE_DIR" => "relative"))
    end
  end

  def test_entry_rejects_dirty_tracked_tree_and_gate_mismatch
    File.write(File.join(@root, "parentodo-ios/project.yml"), "name: Changed\n")
    assert_raises(RuntimeError) do
      FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env)
    end

    run_git("checkout", "--", "parentodo-ios/project.yml")
    File.write(File.join(@evidence, FamilyCreateReleaseCheckpoint::GATE_FILE), JSON.generate({
      "expected_release_sha" => @sha,
      "project_yml_sha256" => "0" * 64
    }))
    assert_raises(RuntimeError) do
      FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env)
    end
  end

  def test_after_xcodegen_snapshots_ignored_project
    FamilyCreateReleaseCheckpoint.after_xcodegen!(repo_root: @root, env: @env)
    assert File.file?(File.join(@evidence, "pbxproj-after-xcodegen.pbxproj"))
    payload = JSON.parse(File.read(File.join(@evidence, "fastlane-after-xcodegen.json")))
    assert_equal [1, 1], payload.fetch("current_project_versions")
  end

  def test_increment_allows_only_consistent_integer_versions
    FamilyCreateReleaseCheckpoint.after_xcodegen!(repo_root: @root, env: @env)
    File.write(project_file, pbxproj(42))
    FamilyCreateReleaseCheckpoint.after_increment!(repo_root: @root, env: @env)
    payload = JSON.parse(File.read(File.join(@evidence, "fastlane-after-increment.json")))
    assert_equal [42, 42], payload.fetch("current_versions")
  end

  def test_increment_rejects_non_version_project_change
    FamilyCreateReleaseCheckpoint.after_xcodegen!(repo_root: @root, env: @env)
    File.write(project_file, "#{pbxproj(42)}OTHER = changed;\n")
    assert_raises(RuntimeError) do
      FamilyCreateReleaseCheckpoint.after_increment!(repo_root: @root, env: @env)
    end
  end

  def test_increment_rejects_missing_or_inconsistent_version_change
    FamilyCreateReleaseCheckpoint.after_xcodegen!(repo_root: @root, env: @env)
    assert_raises(RuntimeError) do
      FamilyCreateReleaseCheckpoint.after_increment!(repo_root: @root, env: @env)
    end

    File.write(project_file, "CURRENT_PROJECT_VERSION = 2;\nCURRENT_PROJECT_VERSION = 3;\n")
    assert_raises(RuntimeError) do
      FamilyCreateReleaseCheckpoint.after_increment!(repo_root: @root, env: @env)
    end
  end

  private

  def project_file
    File.join(@root, "parentodo-ios/Parentodo.xcodeproj/project.pbxproj")
  end

  def pbxproj(version)
    "CURRENT_PROJECT_VERSION = #{version};\nSETTING = stable;\nCURRENT_PROJECT_VERSION = #{version};\n"
  end

  def run_git(*args)
    stdout, stderr, status = Open3.capture3("git", "-C", @root, *args)
    raise stderr unless status.success?
    stdout
  end

  def write_gate
    digest = Digest::SHA256.file(File.join(@root, "parentodo-ios/project.yml")).hexdigest
    File.write(File.join(@evidence, FamilyCreateReleaseCheckpoint::GATE_FILE), JSON.generate({
      "expected_release_sha" => @sha,
      "project_yml_sha256" => digest
    }))
  end
end
