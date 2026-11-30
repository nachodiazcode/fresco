import Darwin
import FrescoCore
import Foundation

@main
enum FrescoMain {
    static func main() {
        if CommandLine.arguments.contains("--self-check") {
            let report = HardwareCheck.run(seconds: 2)
            print(report.text)
            Darwin.exit(report.passed ? 0 : 1)
        }
        FrescoApp.main()
    }
}
