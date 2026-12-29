//
//  CrashReporter+Storage.swift
//  EngineKit
//
//  Report building, logging and on-disk persistence helpers of CrashReporter.
//

import Foundation
import os.log

extension CrashReporter {
    func inferCrashType(from severity: Severity) -> CrashReport.CrashType {
        switch severity {
        case .fatal:
            return .fatalError
        case .error:
            return .swiftError
        default:
            return .unknown
        }
    }
    
    func logCrashReport(_ report: CrashReport, severity: Severity) {
        let osLogType: OSLogType
        switch severity {
        case .debug:
            osLogType = .debug
        case .info:
            osLogType = .info
        case .warning:
            osLogType = .default
        case .error:
            osLogType = .error
        case .fatal:
            osLogType = .fault
        }
        
        logger.log(
            level: osLogType,
            "Crash Report: Type=\(report.crashType.rawValue), Reason=\(report.reason), App Version=\(report.appVersion), OS Version=\(report.osVersion), Device=\(report.deviceModel), Metadata=\(report.metadata)"
        )
        
        if let stackTrace = report.stackTrace {
            logger.error("Stack trace:\(stackTrace)")
        }
    }
    
    func saveCrashReport(_ report: CrashReport) {
        let filename = report.id.uuidString + ".json"
        let fileURL = crashReportsDirectory.appendingPathComponent(filename)
        
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(report)
            try data.write(to: fileURL)
            
            logger.debug("Saved crash report to \(fileURL.path)")
            
            // Clean up old reports if we have too many
            cleanupOldReports()
        } catch {
            logger.error("Failed to save crash report: \(error.localizedDescription)")
        }
    }
    
    func cleanupOldReports() {
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: crashReportsDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey]
            )
            
            if files.count > maxCrashReports {
                // Sort by modification date, oldest first
                let sortedFiles = files.sorted { file1, file2 in
                    let date1 = try? file1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? Date.distantPast
                    let date2 = try? file2.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? Date.distantPast
                    return date1! < date2!
                }
                
                // Delete oldest files
                let filesToDelete = sortedFiles.prefix(files.count - maxCrashReports)
                for file in filesToDelete {
                    try FileManager.default.removeItem(at: file)
                }
                
                logger.debug("Cleaned up \(filesToDelete.count) old crash reports")
            }
        } catch {
            logger.warning("Failed to cleanup old crash reports: \(error.localizedDescription)")
        }
    }
    
    func captureStackTrace() -> String {
        let threads = Thread.callStackSymbols
        return threads.joined(separator: "\n")
    }
    
    func getDeviceModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &machine, &size, nil, 0)
        return String(cString: machine)
    }
}
