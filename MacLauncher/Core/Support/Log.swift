import Foundation
import os

enum Log {
    static let subsystem = AppPaths.defaultBundleIdentifier

    static let app = Logger(subsystem: subsystem, category: "app")
    static let updates = Logger(subsystem: subsystem, category: "updates")
}
