import Foundation

enum DaemonAuthentication: Equatable {
    case localCredential(String)
    case password(String)

    var helloValue: [String: String] {
        switch self {
        case .localCredential(let token): ["kind": "localCredential", "token": token]
        case .password(let password): ["kind": "password", "password": password]
        }
    }
}
