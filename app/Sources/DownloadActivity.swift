import Foundation
import UIKit
import ActivityKit

/// Live Activities are a display only; URLSession remains responsible for work.
@MainActor
final class DownloadActivityCoordinator {
    static let shared = DownloadActivityCoordinator()
    private var lastUpdate: [UUID: TimeInterval] = [:]
    private var pending: [UUID: Task<Void, Never>] = [:]
    private var ending = Set<String>()

    func sync(_ records: [BackgroundDownload], force: Bool = false) {
        guard #available(iOS 16.1, *) else { return }
        let ids = Set(records.map { $0.id.uuidString })
        for activity in Activity<DownloadActivityAttributes>.activities where !ids.contains(activity.attributes.downloadID) && !ending.contains(activity.attributes.downloadID) && activity.activityState == .active {
            Task { await activity.end(using: nil, dismissalPolicy: .immediate) }
        }
        for record in records {
            let existing = Activity<DownloadActivityAttributes>.activities.first { $0.attributes.downloadID == record.id.uuidString && $0.activityState == .active }
            if record.status == .failed || record.status == .completed {
                if existing != nil { end(record.id, status: L(record.status == .completed ? "Imported" : "Failed")) }
                continue
            }
            let state = DownloadActivityAttributes.ContentState(status: status(record), received: record.received, expected: record.expected)
            if let activity = existing {
                let now = ProcessInfo.processInfo.systemUptime
                guard force || now - (lastUpdate[record.id] ?? 0) >= 5 else { continue }
                lastUpdate[record.id] = now
                let previous = pending[record.id]
                pending[record.id] = Task {
                    await previous?.value
                    await activity.update(using: state)
                }
            } else if UIApplication.shared.applicationState == .active && ActivityAuthorizationInfo().areActivitiesEnabled {
                do {
                    _ = try Activity.request(attributes: DownloadActivityAttributes(downloadID: record.id.uuidString, name: record.name), contentState: state, pushType: nil)
                    lastUpdate[record.id] = ProcessInfo.processInfo.systemUptime
                } catch { /* Activities can be disabled or limited by iOS. */ }
            }
        }
    }

    func end(_ id: UUID, status: String) {
        guard #available(iOS 16.1, *),
              let activity = Activity<DownloadActivityAttributes>.activities.first(where: { $0.attributes.downloadID == id.uuidString }) else { return }
        guard ending.insert(id.uuidString).inserted else { return }
        let previous = pending.removeValue(forKey: id)
        lastUpdate[id] = nil
        let content = DownloadActivityAttributes.ContentState(status: status, received: 0, expected: 0)
        Task {
            await previous?.value
            await activity.end(using: content, dismissalPolicy: .after(Date().addingTimeInterval(60)))
            ending.remove(id.uuidString)
        }
    }

    private func status(_ record: BackgroundDownload) -> String {
        switch record.status {
        case .queued: return L("Queued")
        case .completed: return L("Imported")
        case .downloading: return L("Downloading")
        case .paused: return L("Paused")
        case .ready, .importing: return L("Importing")
        case .failed: return L("Failed")
        }
    }
}
