//
//  MCPCatalog+Schema.swift
//  cameraman-mcp
//
//  Split out of MCPCatalog.swift. Schema builders and tool annotations.
//

import Foundation
import EngineKit

extension MCPTools {
    // MARK: - Schema builders

    /// MCP annotations (spec 2025-03-26+), sent minimally because every byte is tokens on each
    /// session: readOnlyHint for reads, destructiveHint true for removals, and destructiveHint
    /// false for other writes (the spec default is true, so it must be stated).
    static let readOnlyTools: Set<String> = [
        "preview_frame",
        "list_projects", "get_project", "get_job_status", "get_captions",
    ]
    static let destructiveTools: Set<String> = [
        "delete_project", "delete_clip", "delete_range", "remove_track", "remove_adjustment",
        "clear_adjustments", "delete_overlay", "cancel_job",
    ]

    static func annotations(for name: String) -> [String: Bool] {
        if readOnlyTools.contains(name) { return ["readOnlyHint": true] }
        return ["destructiveHint": destructiveTools.contains(name)]
    }

    static func tool(_ name: String, _ description: String,
                             properties: [String: Any], required: [String]) -> [String: Any] {
        [
            "name": name,
            "description": description,
            "annotations": annotations(for: name),
            "inputSchema": [
                "type": "object",
                "properties": properties,
                "required": required
            ]
        ]
    }

    static func str(_ description: String) -> [String: Any] {
        ["type": "string", "description": description]
    }

    static func strEnum(_ description: String, _ values: [String]) -> [String: Any] {
        ["type": "string", "description": description, "enum": values]
    }

    static func num(_ description: String) -> [String: Any] {
        ["type": "number", "description": description]
    }

    static func bool(_ description: String) -> [String: Any] {
        ["type": "boolean", "description": description]
    }

    static func object(_ description: String) -> [String: Any] {
        ["type": "object", "description": description]
    }

    static func array(_ description: String) -> [String: Any] {
        ["type": "array", "description": description, "items": ["type": "string"]]
    }
}
