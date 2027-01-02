@preconcurrency import BackgroundTasks
import Foundation

/// Background App Refresh + background processing.
///
/// The `fetch` and `processing` background modes (project.yml) are what make
/// LastWave appear under Settings → General → Background App Refresh; the
/// `audio` mode is what keeps playback running with the screen off. iOS
/// decides when these tasks actually run — the dates below are the earliest
/// we would like, never a promise — and a sideloaded install gets the same
/// treatment as any other app, no better and no worse.
enum BackgroundRefresh {
    static let refreshID = "in.clashprojects.lastwave.refresh"
    static let maintenanceID = "in.clashprojects.lastwave.maintenance"

    /// Must run before the app finishes launching, so this is called from
    /// `LastWaveApp.init`. Registering twice is refused by the system, so
    /// the result is deliberately ignored.
    static func register(services: AppServices) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshID, using: nil) { task in
            guard let task = task as? BGAppRefreshTask else { return task.setTaskCompleted(success: false) }
            schedule()
            run(task) {
                // A release check is small and quick, which is all an app
                // refresh window (about 30 seconds) is good for.
                await UpdateChecker.shared.checkIfDue()
            }
        }
        BGTaskScheduler.shared.register(forTaskWithIdentifier: maintenanceID, using: nil) { task in
            guard let task = task as? BGProcessingTask else { return task.setTaskCompleted(success: false) }
            schedule()
            run(task) {
                // Housekeeping that should not compete with playback:
                // trim the play cache back inside its size limit.
                services.playCache.prune()
            }
        }
    }

    /// Asks iOS for the next refresh and maintenance windows. Safe to call
    /// often (launch, entering the background, after each run): submitting
    /// replaces any pending request with the same identifier.
    static func schedule() {
        let refresh = BGAppRefreshTaskRequest(identifier: refreshID)
        refresh.earliestBeginDate = Date(timeIntervalSinceNow: 6 * 60 * 60)
        try? BGTaskScheduler.shared.submit(refresh)

        let maintenance = BGProcessingTaskRequest(identifier: maintenanceID)
        maintenance.requiresNetworkConnectivity = false
        maintenance.requiresExternalPower = false
        maintenance.earliestBeginDate = Date(timeIntervalSinceNow: 24 * 60 * 60)
        try? BGTaskScheduler.shared.submit(maintenance)
    }

    /// Runs the work, honouring the system's expiration handler: if iOS
    /// reclaims the window, the work is cancelled and the task is reported
    /// unfinished rather than the app being killed for overrunning.
    private static func run(_ task: BGTask, work: @escaping @MainActor () async -> Void) {
        let job = Task { @MainActor in
            await work()
            if !Task.isCancelled { task.setTaskCompleted(success: true) }
        }
        task.expirationHandler = {
            job.cancel()
            task.setTaskCompleted(success: false)
        }
    }
}
