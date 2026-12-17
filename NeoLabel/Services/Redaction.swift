//
//  Redaction.swift
//  NeoLabel
//
//  Printer addresses can contain a password: ipp://user:secret@host/...
//  Everything the app shows, copies or logs goes through hidingPasswords,
//  so the password never appears on screen or in a log. Only the real
//  command receives the real URI.
//

import Foundation

nonisolated enum Redaction {
    static let mask = "•••"

    /// "ipp://anna:secret@10.0.0.5/ipp" becomes "ipp://anna:•••@10.0.0.5/ipp".
    /// A user name without a password is kept, it is not secret.
    static func hidingPasswords(_ text: String) -> String {
        text.replacing(/:\/\/([^\/\s:@'"]+):[^\/\s@'"]+@/) { match in
            "://\(match.output.1):\(mask)@"
        }
    }
}
