import Darwin
import Foundation

/// The embedded XPC service owns this process and its two anonymous pipes.
package final class WorkerProcess {
    private let worker = Process()
    private let requests = Pipe()
    private let responses = Pipe()

    package var writer: FileHandle { requests.fileHandleForWriting }
    package var reader: FileHandle { responses.fileHandleForReading }
    package var pid: Int32 { worker.processIdentifier }

    package init(resources: URL, root: URL, attempt: URL) throws {
        let python = resources.appending(path: "Python/bin/python3.11")
        guard FileManager.default.isExecutableFile(atPath: python.path) else { throw WorkerError.unavailable }
        worker.executableURL = python
        worker.arguments = ["-s", "-B", "-P", "-m", "themegrade_worker", "--staging-root", root.path]
        worker.environment = [
            "PYTHONPATH": resources.appending(path: "Analysis").path + ":" + resources.appending(path: "AnalysisDependencies").path,
            "PYTHONNOUSERSITE": "1", "OPENBLAS_NUM_THREADS": "1", "VECLIB_MAXIMUM_THREADS": "1", "LC_ALL": "C"
        ]
        worker.currentDirectoryURL = attempt
        worker.standardInput = requests
        worker.standardOutput = responses
        worker.standardError = FileHandle.nullDevice
        do { try worker.run() }
        catch { throw WorkerError.unavailable }
    }

    package func stop() {
        try? writer.close()
        if worker.isRunning {
            worker.terminate()
            let deadline = ProcessInfo.processInfo.systemUptime + 0.2
            while worker.isRunning && ProcessInfo.processInfo.systemUptime < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if worker.isRunning { Darwin.kill(pid, SIGKILL) }
        }
        worker.waitUntilExit()
        try? reader.close()
    }
}
