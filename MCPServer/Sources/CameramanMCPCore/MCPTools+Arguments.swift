//
//  MCPTools+Arguments.swift
//  cameraman-mcp
//
//  Typed accessors for the untyped JSON arguments of a tool call.
//

import Foundation

// MARK: - Argument parsing

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) throws -> String {
        guard let value = self[key] as? String else { throw MCPToolError("Missing string argument '\(key)'") }
        return value
    }

    func optStr(_ key: String) -> String? { self[key] as? String }
    func optStrArray(_ key: String) -> [String]? { (self[key] as? [Any])?.compactMap { $0 as? String } }

    func num(_ key: String) throws -> Double {
        if let d = self[key] as? Double { return d }
        if let i = self[key] as? Int { return Double(i) }
        if let s = self[key] as? String, let d = Double(s) { return d }
        throw MCPToolError("Missing number argument '\(key)'")
    }

    func optNum(_ key: String) -> Double? {
        if let d = self[key] as? Double { return d }
        if let i = self[key] as? Int { return Double(i) }
        if let s = self[key] as? String, let d = Double(s) { return d }
        return nil
    }

    func bool(_ key: String) throws -> Bool {
        if let b = self[key] as? Bool { return b }
        if let i = self[key] as? Int { return i != 0 }
        throw MCPToolError("Missing boolean argument '\(key)'")
    }

    func uuid(_ key: String) throws -> UUID {
        let raw = try str(key)
        guard let id = UUID(uuidString: raw) else { throw MCPToolError("Invalid UUID for '\(key)': \(raw)") }
        return id
    }

    func optUUID(_ key: String) -> UUID? {
        guard let raw = self[key] as? String else { return nil }
        return UUID(uuidString: raw)
    }

    func optBool(_ key: String) -> Bool? {
        if let b = self[key] as? Bool { return b }
        if let i = self[key] as? Int { return i != 0 }
        return nil
    }

    /// Coerce a nested object into `[String: Double]` (effect parameters).
    func doubleDict(_ key: String) -> [String: Double] {
        guard let raw = self[key] as? [String: Any] else { return [:] }
        var out: [String: Double] = [:]
        for (k, v) in raw {
            if let d = v as? Double { out[k] = d }
            else if let i = v as? Int { out[k] = Double(i) }
            else if let s = v as? String, let d = Double(s) { out[k] = d }
        }
        return out
    }
}
