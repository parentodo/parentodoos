final class S3 { func `sign Out`(reason: SignOutReason) async throws {} }
let s3 = S3()
try await s3.`sign Out`(reason: .x)
