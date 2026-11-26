import Foundation

enum Fixtures {
    /// A recovery set that par2cmdline 2.0.0 created next to the files it protects, with
    /// `par2 create -s64 -c4 -n2 files.par2 fox.txt data.bin docs/readme.txt`:
    /// slices of 64 bytes, 21 of them, and 4 recovery slices in 2 recovery files.
    static let par2Folder = Bundle.module.url(forResource: "Par2", withExtension: nil, subdirectory: "Fixtures")!
}
