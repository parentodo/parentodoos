require "digest"
require "fileutils"
require "json"
require "minitest/autorun"
require "open3"
require "tmpdir"
require "rbconfig"
require "timeout"
require_relative "family_create_release_checkpoint"

class FamilyCreateReleaseCheckpointTest < Minitest::Test
  def setup
    @tmp = Dir.mktmpdir("family-release-checkpoint")
    @root = File.join(@tmp, "repo")
    FileUtils.mkdir_p(File.join(@root, "parentodo-ios/Parentodo.xcodeproj"))
    FileUtils.mkdir_p(File.join(@tmp, "evidence"), mode: 0o700)
    @evidence = File.realpath(File.join(@tmp, "evidence"))
    File.chmod(0o700, @evidence)
    File.write(File.join(@root, ".gitignore"), "parentodo-ios/build/\nparentodo-ios/Parentodo.xcodeproj/project.pbxproj\n")
    File.write(File.join(@root, "parentodo-ios/project.yml"), "name: Parentodo\n")
    File.write(project_file, pbxproj(1))
    run_git("init", "-q")
    run_git("config", "user.email", "test@example.com")
    run_git("config", "user.name", "Test")
    run_git("checkout", "-qb", "dev/build")
    run_git("add", ".gitignore", "parentodo-ios/project.yml")
    run_git("commit", "-qm", "initial")
    @sha = run_git("rev-parse", "HEAD").strip
    @env = {
      "EXPECTED_RELEASE_SHA" => @sha,
      "RELEASE_EVIDENCE_DIR" => @evidence
    }
  end

  def teardown
    FileUtils.remove_entry(@tmp) if @tmp && File.exist?(@tmp)
  end

  def test_prepare_gate_and_validate_entry_accept_exact_packet
    prepare_packet!

    assert_equal @evidence, FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env).fetch(:evidence_dir).to_s
    assert_equal 0o600, mode(FamilyCreateReleaseCheckpoint::GATE_FILE)
    assert_equal 0o600, mode(FamilyCreateReleaseCheckpoint::MANIFEST_FILE)
    FamilyCreateReleaseCheckpoint::VALID_GATES.each do |gate|
      assert_equal 0o600, mode("#{gate}.receipt.json")
      assert_equal 0o600, mode("#{gate}.log")
    end
  end

  def test_validate_entry_rejects_detached_wrong_branch_and_dirty_trees
    cases = {
      "detached HEAD" => lambda { run_git("checkout", "--detach") },
      "wrong branch" => lambda { run_git("checkout", "-qb", "release-candidate") },
      "tracked dirty tree" => lambda { File.write(File.join(@root, "parentodo-ios/project.yml"), "name: Changed\n") },
      "untracked dirty tree" => lambda { File.write(File.join(@root, "unexpected.txt"), "dirty\n") }
    }

    cases.each do |name, mutate|
      reset_fixture!
      prepare_packet!
      mutate.call
      assert_raises(RuntimeError, name) { FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env) }
    end
  end

  def test_prepare_gate_rejects_invalid_receipt_schema_before_writing_packet
    write_receipts!
    mutate_receipt("strict_lint") { |payload| payload["unexpected"] = true }

    assert_raises(RuntimeError) { FamilyCreateReleaseCheckpoint.prepare_gate!(repo_root: @root, env: @env) }
    refute File.exist?(File.join(@evidence, FamilyCreateReleaseCheckpoint::MANIFEST_FILE))
    refute File.exist?(File.join(@evidence, FamilyCreateReleaseCheckpoint::GATE_FILE))
  end

  def test_validate_entry_rejects_schema_type_time_and_numeric_variants
    cases = {
      "gate unknown key" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::GATE_FILE) { |payload| payload["unexpected"] = true } },
      "gate missing key" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::GATE_FILE) { |payload| payload.delete("created_at_utc") } },
      "gate wrong schema type" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::GATE_FILE) { |payload| payload["schema_version"] = "1" } },
      "uppercase gate SHA" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::GATE_FILE) { |payload| payload["expected_release_sha"] = @sha.upcase } },
      "non-UTC gate timestamp" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::GATE_FILE) { |payload| payload["created_at_utc"] = "2026-07-13T12:00:00+00:00" } },
      "manifest unknown key" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::MANIFEST_FILE) { |payload| payload["unexpected"] = true } },
      "manifest coverage wrong type" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::MANIFEST_FILE) { |payload| payload["coverage_percent"] = "85" } },
      "manifest coverage below threshold" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::MANIFEST_FILE) { |payload| payload["coverage_percent"] = 79 } },
      "receipt missing command" => lambda { mutate_receipt("strict_lint") { |payload| payload.delete("command") } },
      "receipt wrong status type" => lambda { mutate_receipt("strict_lint") { |payload| payload["status"] = true } },
      "receipt non-UTC timestamp" => lambda { mutate_receipt("strict_lint") { |payload| payload["started_at_utc"] = "2026-07-13T12:00:00+00:00" } },
      "receipt coverage below threshold" => lambda { mutate_receipt("local_build") { |payload| payload["coverage_percent"] = 79 } }
    }

    cases.each do |name, mutate|
      reset_fixture!
      prepare_packet!
      mutate.call
      assert_raises(RuntimeError, name) { FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env) }
    end
  end

  def test_validate_entry_rejects_nan_and_duplicate_json_keys
    prepare_packet!
    manifest_path = File.join(@evidence, FamilyCreateReleaseCheckpoint::MANIFEST_FILE)
    File.write(manifest_path, File.read(manifest_path).sub('"coverage_percent":85', '"coverage_percent":NaN'))
    File.chmod(0o600, manifest_path)
    assert_raises(RuntimeError) { FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env) }

    reset_fixture!
    prepare_packet!
    gate_path = File.join(@evidence, FamilyCreateReleaseCheckpoint::GATE_FILE)
    gate = JSON.parse(File.read(gate_path))
    File.write(gate_path, "{\"schema_version\":1,\"schema_version\":1,\"expected_release_sha\":\"#{gate.fetch("expected_release_sha")}\",\"project_yml_sha256\":\"#{gate.fetch("project_yml_sha256")}\",\"created_at_utc\":\"#{gate.fetch("created_at_utc")}\",\"verification_manifest_sha256\":\"#{gate.fetch("verification_manifest_sha256")}\"}\n")
    File.chmod(0o600, gate_path)
    assert_raises(RuntimeError) { FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env) }
  end

  def test_validate_entry_rejects_mode_symlink_escape_digest_sha_and_project_mismatches
    cases = {
      "receipt mode" => lambda { File.chmod(0o644, File.join(@evidence, "strict_lint.receipt.json")) },
      "receipt artifact symlink" => lambda {
        log_path = File.join(@evidence, "strict_lint.log")
        outside = File.join(@tmp, "outside.log")
        File.write(outside, "verification output\n")
        File.chmod(0o600, outside)
        FileUtils.rm_f(log_path)
        File.symlink(outside, log_path)
      },
      "receipt artifact path escape" => lambda {
        outside = File.join(@tmp, "outside.log")
        File.write(outside, "verification output\n")
        File.chmod(0o600, outside)
        mutate_receipt("strict_lint") do |payload|
          payload["artifact_path"] = outside
          payload["artifact_sha256"] = Digest::SHA256.file(outside).hexdigest
        end
      },
      "receipt artifact digest mismatch" => lambda { mutate_receipt("strict_lint") { |payload| payload["artifact_sha256"] = "0" * 64 } },
      "receipt SHA mismatch" => lambda { mutate_receipt("strict_lint") { |payload| payload["started_at_sha"] = "0" * 40 } },
      "project digest mismatch" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::GATE_FILE) { |payload| payload["project_yml_sha256"] = "0" * 64 } },
      "manifest digest mismatch" => lambda { mutate_json(FamilyCreateReleaseCheckpoint::GATE_FILE) { |payload| payload["verification_manifest_sha256"] = "0" * 64 } }
    }

    cases.each do |name, mutate|
      reset_fixture!
      prepare_packet!
      mutate.call
      assert_raises(RuntimeError, name) { FamilyCreateReleaseCheckpoint.validate_entry!(repo_root: @root, env: @env) }
    end
  end

  def test_fastlane_checkpoint_checks_continue_to_validate_the_packet
    prepare_packet!
    FamilyCreateReleaseCheckpoint.after_xcodegen!(repo_root: @root, env: @env)
    assert_equal 0o600, mode("pbxproj-after-xcodegen.pbxproj")

    File.write(project_file, pbxproj(42))
    FamilyCreateReleaseCheckpoint.after_increment!(repo_root: @root, env: @env)
    payload = JSON.parse(File.read(File.join(@evidence, "fastlane-after-increment.json")))
    assert_equal [42, 42], payload.fetch("current_versions")
  end
  def test_after_xcodegen_preserves_binary_pbxproj_bytes
    prepare_packet!
    project_bytes = "#{pbxproj(1)}/* 한글 */\n".encode(Encoding::UTF_8).b
    File.binwrite(project_file, project_bytes)

    FamilyCreateReleaseCheckpoint.after_xcodegen!(repo_root: @root, env: @env)

    snapshot_path = File.join(@evidence, "pbxproj-after-xcodegen.pbxproj")
    assert_equal project_bytes, File.binread(snapshot_path)
    assert_equal 0o600, mode("pbxproj-after-xcodegen.pbxproj")
  end

  def test_runner_writes_exact_receipts_for_all_six_gates
    write_coverage_summary!

    FamilyCreateReleaseCheckpoint::VALID_GATES.each do |gate|
      _stdout, stderr, status = run_runner(gate, RbConfig.ruby, "-e", "exit 0")
      assert status.success?, "#{gate}: #{stderr}"
      receipt = JSON.parse(File.read(File.join(@evidence, "#{gate}.receipt.json")))
      expected_keys = %w[schema_version gate status expected_release_sha started_at_sha completed_at_sha command artifact_path artifact_sha256 started_at_utc completed_at_utc]
      expected_keys << "coverage_percent" if gate == "local_build"
      assert_equal expected_keys.sort, receipt.keys.sort
      assert_equal @sha, receipt.fetch("expected_release_sha")
      assert_equal 0o600, mode("#{gate}.receipt.json")
      assert_equal 0o600, mode("#{gate}.log")
    end
  end
  def test_runner_terminates_surviving_command_process_group_before_writing_receipt
    descendant_path = File.join(@tmp, "descendant-process")
    script = <<~'RUBY'
      require "rbconfig"

      descendant_process_id = Process.spawn(
        RbConfig.ruby,
        "-e",
        'loop do
          STDOUT.write("descendant output\n")
          STDOUT.flush
          sleep 0.05
        end'
      )
      File.write(
        ENV.fetch("DESCENDANT_PID_PATH"),
        [descendant_process_id, Process.pid, Process.getpgrp].join(":")
      )
      STDOUT.write("direct command complete\n")
      STDOUT.flush
    RUBY

    started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    output, status = run_runner_with_timeout(
      "strict_lint",
      RbConfig.ruby,
      "-e",
      script,
      env: @env.merge("DESCENDANT_PID_PATH" => descendant_path),
      timeout_seconds: 3,
      command_process_group_path: descendant_path
    )
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at

    assert status.success?, output
    assert_operator elapsed, :<, 3
    descendant_process_id, direct_process_id, process_group = File.read(descendant_path).split(":").map(&:to_i)
    assert_equal direct_process_id, process_group

    receipt_path = File.join(@evidence, "strict_lint.receipt.json")
    log_path = File.join(@evidence, "strict_lint.log")
    receipt = JSON.parse(File.read(receipt_path))
    log_contents = File.binread(log_path)
    assert_includes log_contents, "direct command complete\n"
    assert_equal Digest::SHA256.hexdigest(log_contents), receipt.fetch("artifact_sha256")
    assert_equal 0o600, mode("strict_lint.receipt.json")
    assert_equal 0o600, mode("strict_lint.log")

    assert_process_gone!(descendant_process_id)
    sleep 0.15
    assert_equal log_contents, File.binread(log_path)
  end


  def test_runner_rejects_failed_command_head_change_and_invalid_coverage_without_receipts
    cases = {
      "failed command" => lambda { ["strict_lint", ["/bin/sh", "-c", "exit 1"]] },
      "HEAD change" => lambda { ["strict_lint", ["/bin/sh", "-c", "git commit --allow-empty -qm changed"]] },
      "missing local_build coverage" => lambda { ["local_build", ["/bin/true"]] },
      "malformed local_build coverage" => lambda {
        write_coverage_summary!
        summary_path = File.join(@root, "parentodo-ios/build/test_output/coverage-summary.json")
        File.write(summary_path, "{\"coverage_percent\":85}\n")
        File.chmod(0o600, summary_path)
        ["local_build", ["/bin/true"]]
      },
      "invalid local_build coverage" => lambda {
        write_coverage_summary!(coverage: 79)
        ["local_build", ["/bin/true"]]
      }
    }

    cases.each do |name, command|
      reset_fixture!
      gate, argv = command.call
      _stdout, _stderr, status = run_runner(gate, *argv)
      refute status.success?, name
      refute File.exist?(File.join(@evidence, "#{gate}.receipt.json")), name
    end
  end

  private

  def reset_fixture!
    FileUtils.remove_entry(@tmp) if @tmp && File.exist?(@tmp)
    setup
  end

  def prepare_packet!
    write_receipts!
    FamilyCreateReleaseCheckpoint.prepare_gate!(repo_root: @root, env: @env)
  end

  def write_receipts!
    FamilyCreateReleaseCheckpoint::VALID_GATES.each do |gate|
      log_path = File.join(@evidence, "#{gate}.log")
      File.binwrite(log_path, "#{gate} verification output\n")
      File.chmod(0o600, log_path)
      payload = {
        "schema_version" => 1,
        "gate" => gate,
        "status" => "passed",
        "expected_release_sha" => @sha,
        "started_at_sha" => @sha,
        "completed_at_sha" => @sha,
        "command" => ["/bin/true"],
        "artifact_path" => log_path,
        "artifact_sha256" => Digest::SHA256.file(log_path).hexdigest,
        "started_at_utc" => "2026-07-13T12:00:00.000000Z",
        "completed_at_utc" => "2026-07-13T12:00:01.000000Z"
      }
      payload["coverage_percent"] = 85 if gate == "local_build"
      write_json("#{gate}.receipt.json", payload)
    end
  end

  def write_coverage_summary!(coverage: 85)
    result_root = File.join(@root, "parentodo-ios/build/test_output/results")
    unit = File.join(result_root, "unit.xcresult")
    integration = File.join(result_root, "integration.xcresult")
    FileUtils.mkdir_p(unit)
    FileUtils.mkdir_p(integration)
    summary_path = File.join(@root, "parentodo-ios/build/test_output/coverage-summary.json")
    FileUtils.mkdir_p(File.dirname(summary_path))
    File.write(summary_path, JSON.generate({
      "schema_version" => 1,
      "coverage_percent" => coverage,
      "minimum_percent" => 80,
      "unit_xcresult" => File.realpath(unit),
      "integration_xcresult" => File.realpath(integration),
      "status" => "passed"
    }))
    File.chmod(0o600, summary_path)
  end

  def run_runner_with_timeout(gate, *command, env:, timeout_seconds:, command_process_group_path:)
    output_path = File.join(@tmp, "runner-timeout-output.log")
    runner_process_id = nil
    status = nil

    File.open(output_path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |output|
      runner_process_id = Process.spawn(
        env,
        "/usr/bin/ruby",
        runner_path,
        "--gate",
        gate,
        "--",
        *command,
        chdir: @root,
        out: output,
        err: output,
        pgroup: true
      )
    end
    status = Timeout.timeout(timeout_seconds) { Process.wait2(runner_process_id).last }

    [File.binread(output_path), status]
  ensure
    if runner_process_id && status.nil?
      command_process_group = process_group_from_file(command_process_group_path)
      terminate_test_process_group!(command_process_group) if command_process_group && command_process_group != runner_process_id
      terminate_test_process_group!(runner_process_id)
    end
  end

  def process_group_from_file(path)
    return unless File.file?(path)

    process_group = File.read(path).split(":").last.to_i
    process_group if process_group.positive?
  end

  def terminate_test_process_group!(process_group)
    Process.kill("KILL", -process_group)
  rescue Errno::ESRCH
    nil
  ensure
    wait_for_test_process_exit!(process_group)
  end

  def wait_for_test_process_exit!(process_id)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1

    loop do
      begin
        return if Process.waitpid(process_id, Process::WNOHANG)
      rescue Errno::ECHILD
        return
      end

      return if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      sleep 0.01
    end
  end

  def assert_process_gone!(process_id)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1

    loop do
      begin
        Process.kill(0, process_id)
      rescue Errno::ESRCH
        return
      end

      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.01
    end

    flunk "descendant process #{process_id} is still alive"
  end
  def run_runner(gate, *command)
    Open3.capture3(@env, "/usr/bin/ruby", runner_path, "--gate", gate, "--", *command, chdir: @root)
  end

  def runner_path
    File.expand_path("../../scripts/release/run-release-verification.rb", __dir__)
  end

  def mutate_receipt(gate)
    mutate_json("#{gate}.receipt.json") { |payload| yield payload }
  end

  def mutate_json(name)
    path = File.join(@evidence, name)
    payload = JSON.parse(File.read(path))
    yield payload
    write_json(name, payload)
  end

  def write_json(name, payload)
    path = File.join(@evidence, name)
    File.write(path, JSON.generate(payload))
    File.chmod(0o600, path)
  end

  def mode(name)
    File.stat(File.join(@evidence, name)).mode & 0o777
  end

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
end
