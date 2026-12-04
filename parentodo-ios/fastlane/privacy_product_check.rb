# The built-product privacy check (scripts/verify/privacy-code-scan.js --shipped) on the archived app, run after the
# archive and before any upload. A hit, or an archive with no app, raises, so the lane stops with nothing uploaded.
module PrivacyProductCheck
  SCANNER = File.expand_path("../../scripts/verify/privacy-code-scan.js", __dir__)

  def self.check_archive!(archive_path)
    raise "privacy check: the archive step left no archive path, so nothing is checked or uploaded" if archive_path.to_s.empty?

    app = File.join(archive_path, "Products", "Applications", "Parentodo.app")
    return if system("node", SCANNER, "--shipped", app)

    raise "privacy check failed on #{app}; nothing was uploaded. Fix: remove each hit it printed, then rerun the deploy."
  end
end
