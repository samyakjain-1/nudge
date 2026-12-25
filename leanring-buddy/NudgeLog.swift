//
//  NudgeLog.swift
//  leanring-buddy
//
//  A plain text log at ~/Library/Logs/Nudge/nudge.log that survives a crash. It
//  records what the app was doing, crashes with their stack, and the main thread
//  freezing. Lines also appear in the Xcode console.
//
//  Never write API keys, what the user said, what Claude replied or anything
//  from the screen. Log sizes and counts instead.
//
//  Everything here is nonisolated: it is called from any thread, and a crash or
//  freeze has to be recorded while the main actor is unable to run.
//

import Darwin
import Foundation
import ObjectiveC

nonisolated enum NudgeLog {
    static let logFileURL = FileManager.default
        .urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Nudge/nudge.log")

    /// A log this large is set aside at the next launch.
    private static let maximumLogFileBytes = 2_000_000

    private static let lock = NSLock()
    /// Kept open so the crash handler can write without opening or allocating anything.
    nonisolated(unsafe) private static var logFileDescriptor: Int32 = -1
    nonisolated(unsafe) private static var mainThreadWatchdog: MainThreadWatchdog?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    /// Opens the log and starts watching for crashes and freezes. Call once, at launch.
    static func start() {
        openLogFile()
        installCrashHandlers()
        let watchdog = MainThreadWatchdog()
        watchdog.start()
        mainThreadWatchdog = watchdog

        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        record("──── Nudge \(appVersion) started, macOS \(ProcessInfo.processInfo.operatingSystemVersionString) ────")
    }

    /// Adds one line, marked with the time and whether it came from the main thread.
    static func record(_ message: String) {
        lock.lock()
        defer { lock.unlock() }

        let threadName = Thread.isMainThread ? "main" : "background"
        let line = "\(timeFormatter.string(from: Date())) [\(threadName)] \(message)\n"
        print("📋 " + line, terminator: "")

        // Written straight to the file, not buffered, so a crash can't lose it
        guard logFileDescriptor >= 0 else { return }
        _ = line.utf8CString.withUnsafeBufferPointer { bytes in
            write(logFileDescriptor, bytes.baseAddress, bytes.count - 1)
        }
    }

    private static func openLogFile() {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: logFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let currentSize = (try? fileManager.attributesOfItem(atPath: logFileURL.path)[.size] as? Int) ?? 0
        if currentSize > maximumLogFileBytes {
            let previousLogFileURL = logFileURL.deletingLastPathComponent().appendingPathComponent("nudge-previous.log")
            try? fileManager.removeItem(at: previousLogFileURL)
            try? fileManager.moveItem(at: logFileURL, to: previousLogFileURL)
        }

        logFileDescriptor = open(logFileURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
    }

    private static func installCrashHandlers() {
        // Objective-C exceptions are recorded as they are thrown: AppKit crashes on
        // some, such as a layout loop, without calling the uncaught handler
        previousExceptionPreprocessor = objc_setExceptionPreprocessor { thrownObject in
            NudgeLog.recordThrownException(thrownObject)
            return NudgeLog.previousExceptionPreprocessor?(thrownObject) ?? thrownObject
        }

        // Swift traps and wrong-thread checks arrive as SIGTRAP
        for signalNumber in [SIGTRAP, SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE] {
            signal(signalNumber) { receivedSignalNumber in
                NudgeLog.recordCrashSignal(receivedSignalNumber)
                // Returning then crashes as usual, so macOS still writes its report
                signal(receivedSignalNumber, SIG_DFL)
            }
        }
    }

    nonisolated(unsafe) private static var previousExceptionPreprocessor: objc_exception_preprocessor?
    nonisolated(unsafe) private static var recordedExceptionCount = 0

    /// Some exceptions are caught and harmless, so only the first few are kept.
    private static func recordThrownException(_ thrownObject: Any) {
        guard recordedExceptionCount < 20, let exception = thrownObject as? NSException else { return }
        recordedExceptionCount += 1
        record("EXCEPTION \(exception.name.rawValue): \(exception.reason ?? "no reason")\n"
            + Thread.callStackSymbols.joined(separator: "\n"))
    }

    /// Runs inside a crashing process, where almost nothing is safe to call: only
    /// fixed text and `write`, with no locks and no Swift strings.
    private static func recordCrashSignal(_ signalNumber: Int32) {
        guard logFileDescriptor >= 0 else { return }

        func writeFixedText(_ text: StaticString) {
            text.withUTF8Buffer { bytes in
                _ = write(logFileDescriptor, bytes.baseAddress, bytes.count)
            }
        }

        writeFixedText("\nCRASH signal ")
        switch signalNumber {
        case SIGTRAP: writeFixedText("SIGTRAP (stopped on purpose: a Swift error, the wrong thread, or an exception above)")
        case SIGABRT: writeFixedText("SIGABRT (aborted)")
        case SIGSEGV: writeFixedText("SIGSEGV (bad memory access)")
        case SIGBUS: writeFixedText("SIGBUS (bad memory access)")
        case SIGILL: writeFixedText("SIGILL (illegal instruction)")
        default: writeFixedText("SIGFPE (arithmetic error)")
        }
        writeFixedText(pthread_main_np() != 0 ? " on the main thread\n" : " on a background thread\n")

        withUnsafeTemporaryAllocation(of: UnsafeMutableRawPointer?.self, capacity: 64) { stackFrames in
            let frameCount = backtrace(stackFrames.baseAddress, Int32(stackFrames.count))
            backtrace_symbols_fd(stackFrames.baseAddress, frameCount, logFileDescriptor)
        }
    }
}

/// Notices when the main thread stops responding, which looks like the app
/// hanging. A background timer asks the main thread to answer every second.
nonisolated private final class MainThreadWatchdog: @unchecked Sendable {
    private let secondsBeforeReporting: Double = 3
    /// Every property below is only touched on this queue.
    private let watchdogQueue = DispatchQueue(label: "com.nudge.main-thread-watchdog")
    private var timer: DispatchSourceTimer?
    /// When the unanswered question was asked. Uptime, so sleep doesn't count.
    private var unansweredSince: DispatchTime?
    private var hasReportedFreeze = false

    func start() {
        let repeatingTimer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        repeatingTimer.schedule(deadline: .now() + 1, repeating: 1)
        repeatingTimer.setEventHandler { [weak self] in self?.checkMainThread() }
        repeatingTimer.resume()
        timer = repeatingTimer
    }

    private func checkMainThread() {
        if let unansweredSince {
            if !hasReportedFreeze && secondsSince(unansweredSince) >= secondsBeforeReporting {
                hasReportedFreeze = true
                NudgeLog.record("FREEZE the main thread has not responded for \(Int(secondsSince(unansweredSince))) seconds")
            }
            return
        }

        unansweredSince = .now()
        DispatchQueue.main.async { [weak self] in
            self?.watchdogQueue.async { self?.mainThreadAnswered() }
        }
    }

    private func mainThreadAnswered() {
        if hasReportedFreeze, let unansweredSince {
            NudgeLog.record("FREEZE over, the main thread responded after \(Int(secondsSince(unansweredSince))) seconds")
        }
        unansweredSince = nil
        hasReportedFreeze = false
    }

    private func secondsSince(_ time: DispatchTime) -> Double {
        Double(DispatchTime.now().uptimeNanoseconds - time.uptimeNanoseconds) / 1_000_000_000
    }
}
