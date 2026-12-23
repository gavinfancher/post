import CoreServices
import Foundation

/// Marks a file as having come from an email, as Mail does. macOS then checks it before it first runs.
public enum Quarantine {
    public static func mark(_ url: URL) {
        var url = url
        var v = URLResourceValues()
        v.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeEmailAttachment as String,
                                  kLSQuarantineAgentNameKey as String: "post"]
        try? url.setResourceValues(v) // some disks (FAT, network) can't hold it
    }
}
