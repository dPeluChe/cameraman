//
//  RangeSelection.swift
//  App
//

import Foundation
import EngineKit

/// Range selection for timeline editing.
struct RangeSelection: Equatable {
    let startTime: TimeInterval
    let endTime: TimeInterval

    var duration: TimeInterval {
        max(0, endTime - startTime)
    }
}
