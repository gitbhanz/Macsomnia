import CryptoKit
import Darwin
import Foundation
import Security

public enum SecurityClock {
    /// Monotonic elapsed time including sleep; authentication must expire while the lid is closed.
    public static var now: TimeInterval {
        var scale = mach_timebase_info_data_t()
        mach_timebase_info(&scale)
        return Double(mach_continuous_time()) * Double(scale.numer) / Double(scale.denom) / 1_000_000_000
    }
}

public enum SecurityFailure: Error, LocalizedError, Equatable, Sendable {
    case rejected(String)
    public var errorDescription: String? {
        switch self { case .rejected(let message): return message }
    }
}

public struct Enrollment: Codable, Sendable {
    public let publicKey: Data
    /// Secure Enclave-wrapped key handle, not an exportable private key or password.
    public let wrappedKey: Data
    public init(publicKey: Data, wrappedKey: Data) { self.publicKey = publicKey; self.wrappedKey = wrappedKey }
    public var valid: Bool {
        publicKey.count == 64 && (try? P256.Signing.PublicKey(rawRepresentation: publicKey)) != nil
            && (1...8192).contains(wrappedKey.count)
    }
}

public struct ChangeAuthorization: Sendable {
    public static let domain = Data("Macsomnia/change/v3\0".utf8)
    public static let lifetime: TimeInterval = 120
    private var pending: (disabled: Bool, message: Data, expires: TimeInterval)?
    public init() {}

    public static func message(disabled: Bool, nonce: Data) throws -> Data {
        guard nonce.count == 32 else { throw SecurityFailure.rejected("Invalid authorization nonce.") }
        return domain + Data([disabled ? 1 : 0]) + nonce
    }

    public static func validateMessage(_ data: Data, disabled: Bool) -> Bool {
        data.count == domain.count + 33 && data.starts(with: domain) && data[domain.count] == (disabled ? 1 : 0)
    }

    public mutating func issue(disabled: Bool, now: TimeInterval) throws -> Data {
        var nonce = Data(count: 32)
        let status = nonce.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        guard status == errSecSuccess else { throw SecurityFailure.rejected("Secure randomness is unavailable.") }
        let message = try Self.message(disabled: disabled, nonce: nonce)
        pending = (disabled, message, now + Self.lifetime)
        return message
    }

    public mutating func consume(signature: Data, publicKey: Data, now: TimeInterval) throws -> Bool {
        let request = pending
        pending = nil // Consume on every attempt; invalid/expired proofs cannot be retried or replayed.
        guard let request, now < request.expires, signature.count == 64,
              let key = try? P256.Signing.PublicKey(rawRepresentation: publicKey),
              let proof = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
              key.isValidSignature(proof, for: request.message) else {
            throw SecurityFailure.rejected("Authorization is invalid, expired, or already used. Try the toggle again.")
        }
        return request.disabled
    }
}

public enum ProtectedFiles {
    /// Open every directory component without following symbolic links.
    public static func directory(_ path: String, owner: uid_t = 0) throws -> Int32 {
        guard path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
            throw SecurityFailure.rejected("Unsafe protected directory path.")
        }
        var descriptor = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { throw SecurityFailure.rejected("Cannot open protected root.") }
        do {
            for component in path.split(separator: "/") {
                let next = openat(descriptor, String(component), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw SecurityFailure.rejected("Protected path is missing or contains a symbolic link: \(path)") }
                close(descriptor)
                descriptor = next
                try validate(descriptor, owner: owner, isDirectory: true)
            }
            return descriptor
        } catch { close(descriptor); throw error }
    }

    public static func read(_ path: String, maximum: Int = 32768, owner: uid_t = 0) throws -> Data {
        let url = URL(fileURLWithPath: path)
        let parent = try directory(url.deletingLastPathComponent().path, owner: owner)
        defer { close(parent) }
        return try read(in: parent, name: url.lastPathComponent, maximum: maximum, owner: owner)
    }

    public static func read(in parent: Int32, name: String, maximum: Int, owner: uid_t = 0) throws -> Data {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), maximum > 0 else {
            throw SecurityFailure.rejected("Invalid protected filename.")
        }
        try validate(parent, owner: owner, isDirectory: true)
        let descriptor = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw SecurityFailure.rejected("Cannot open protected file: \(name)") }
        defer { close(descriptor) }
        try validate(descriptor, owner: owner, isDirectory: false)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_size >= 0, info.st_size <= maximum else {
            throw SecurityFailure.rejected("Protected file has an unexpected size.")
        }
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count == 0 { return bytes }
            if count < 0 {
                if errno == EINTR { continue }
                throw SecurityFailure.rejected("Couldn’t read protected file.")
            }
            guard bytes.count + count <= maximum else { throw SecurityFailure.rejected("Protected file exceeds its size limit.") }
            bytes.append(contentsOf: buffer.prefix(count))
        }
    }

    public static func validate(_ descriptor: Int32, owner: uid_t, isDirectory: Bool) throws {
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_uid == owner,
              info.st_mode & 0o022 == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(isDirectory ? S_IFDIR : S_IFREG),
              isDirectory || info.st_nlink == 1 else {
            throw SecurityFailure.rejected("Unsafe ownership, permissions, file type, or hard link in protected storage.")
        }
        guard let acl = acl_get_fd_np(descriptor, ACL_TYPE_EXTENDED) else {
            // Darwin returns ENOENT for a valid open inode with no extended ACL.
            if errno == ENOENT { return }
            throw SecurityFailure.rejected("Cannot verify protected file ACL.")
        }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t?
        guard acl_valid(acl) == 0, acl_get_entry(acl, Int32(ACL_FIRST_ENTRY.rawValue), &entry) != 0 else {
            throw SecurityFailure.rejected("Unexpected ACL on protected storage.")
        }
    }
}

public enum BoundedProcess {
    public static let environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C", "LC_ALL": "C"]

    public static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 15,
                           maximumOutput: Int = 16384) throws -> String {
        guard executable.hasPrefix("/"), timeout > 0, maximumOutput > 0 else { throw SecurityFailure.rejected("Invalid process configuration.") }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        let descriptor = output.fileHandleForReading.fileDescriptor
        guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else { throw SecurityFailure.rejected("Cannot configure process output.") }
        try process.run()
        let deadline = SecurityClock.now + timeout
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        func stop() {
            if process.isRunning { process.terminate() }
            let until = SecurityClock.now + 0.3
            while process.isRunning && SecurityClock.now < until { Thread.sleep(forTimeInterval: 0.01) }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            process.waitUntilExit()
        }
        do {
            while true {
                let count = Darwin.read(descriptor, &buffer, buffer.count)
                if count > 0 {
                    guard bytes.count + count <= maximumOutput else { throw SecurityFailure.rejected("System command exceeded its output limit.") }
                    bytes.append(contentsOf: buffer.prefix(count))
                } else if count < 0 && errno != EAGAIN && errno != EINTR {
                    throw SecurityFailure.rejected("Cannot read system command output.")
                }
                if !process.isRunning && count <= 0 { break }
                guard SecurityClock.now < deadline else { throw SecurityFailure.rejected("System command timed out.") }
                if count <= 0 { Thread.sleep(forTimeInterval: 0.01) }
            }
            process.waitUntilExit()
        } catch { stop(); throw error }
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            if text.contains("(-128)") { throw PowerError.cancelled }
            throw PowerError.commandFailed(text.isEmpty ? "System command failed." : text)
        }
        return text
    }
}
