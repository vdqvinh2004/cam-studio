import Foundation
import StudioProject

@main
struct StudioCLI {
    static func main() {
        try? FileHandle.standardError.write(contentsOf: Data("StudioCLI: commands are not implemented yet.\n".utf8))
        exit(2)
    }
}
