# Runs one lane of a Fastfile with every fastlane action stubbed and prints each action as it runs, so a test can read
# the order of archive, check and upload without Xcode, App Store Connect or Crashlytics. The stubbed build_ios_app
# reports STUB_ARCHIVE as its archive (empty: no archive path).
#   ruby fastlane-lane-stub.rb <Fastfile> <lane>
$stdout.sync = true
fastfile, lane_name = ARGV

module SharedValues
  XCODEBUILD_ARCHIVE = :XCODEBUILD_ARCHIVE
  DSYM_OUTPUT_PATH = :DSYM_OUTPUT_PATH
end

module FamilyCreateReleaseCheckpoint
  def self.method_missing(name, *_args)
    puts "checkpoint #{name}"
  end

  def self.respond_to_missing?(*)
    true
  end
end
$LOADED_FEATURES << File.expand_path("family_create_release_checkpoint.rb", File.dirname(fastfile))

module UI
  def self.user_error!(message)
    raise message
  end

  def self.success(message)
    puts "success #{message}"
  end
end

class StubLanes
  attr_reader :lanes, :lane_context

  def initialize
    @lanes = {}
    @lane_context = {}
  end

  def default_platform(*); end

  def desc(*); end

  def platform(_name)
    yield
  end

  def lane(name, &block)
    @lanes[name] = block
  end

  def test(*)
    puts "fastlane test"
  end

  def build_ios_app(options)
    puts "fastlane build_ios_app #{options[:configuration]}"
    archive = ENV.fetch("STUB_ARCHIVE", "")
    @lane_context[SharedValues::XCODEBUILD_ARCHIVE] = archive unless archive.empty?
    @lane_context[SharedValues::DSYM_OUTPUT_PATH] = File.join(Dir.pwd, "Parentodo.app.dSYM.zip")
  end

  def latest_testflight_build_number(*)
    1
  end

  def last_git_commit
    { message: "stub" }
  end

  def sh(*command)
    puts "sh #{command.join(' ')}"
  end

  def method_missing(name, *_args)
    puts "fastlane #{name}"
  end

  def respond_to_missing?(*)
    true
  end
end

stub = StubLanes.new
stub.instance_eval(File.read(fastfile), fastfile)
stub.instance_exec({ skip_tests: true }, &stub.lanes.fetch(lane_name.to_sym))
