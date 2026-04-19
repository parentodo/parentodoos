import Foundation

struct ParentodoUser: Sendable {
    let uid: String
    let email: String
    let displayName: String
    let photoURL: String?
    let authProvider: String
    let signUpDate: Date
    var lastLoginDate: Date
    var lastLoginCity: String?
    var lastLoginCountry: String?
    var attConsentStatus: String
    let locale: String
}
