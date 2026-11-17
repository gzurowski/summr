import zlib

/// The CRC-32 of SFV files and zip archives, computed by the system's zlib.
struct CRC32: StreamingHasher {
    private var value: uLong = 0

    mutating func update(bufferPointer: UnsafeRawBufferPointer) {
        // zlib takes a null buffer as a request for the initial value, which would reset the CRC.
        guard let bytes = bufferPointer.baseAddress, !bufferPointer.isEmpty else {
            return
        }
        value = crc32_z(value, bytes.assumingMemoryBound(to: Bytef.self), bufferPointer.count)
    }

    func finalize() -> [UInt8] {
        withUnsafeBytes(of: UInt32(value).bigEndian, Array.init)
    }
}
