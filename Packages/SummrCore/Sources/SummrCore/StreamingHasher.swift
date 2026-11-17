import CryptoKit

/// Computes a digest from data that arrives in chunks.
protocol StreamingHasher {
    init()
    mutating func update(bufferPointer: UnsafeRawBufferPointer)
    /// The digest's bytes, in the order its hex form lists them.
    func finalize() -> [UInt8]
}

/// Makes a CryptoKit hash function usable as a `StreamingHasher`.
struct CryptoKitHasher<Function: HashFunction>: StreamingHasher {
    private var function = Function()

    mutating func update(bufferPointer: UnsafeRawBufferPointer) {
        function.update(bufferPointer: bufferPointer)
    }

    func finalize() -> [UInt8] {
        Array(function.finalize())
    }
}
