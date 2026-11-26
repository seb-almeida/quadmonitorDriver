import Foundation
import Darwin

/// Private leaf storage, not a sandbox: same-UID malware and symlinked ancestors
/// above the opened parent remain outside this boundary. Never chmod ancestors.
public enum NativeFiles {
    public enum Failure: Error { case unsafePath, unsafeDirectory, unsafeFile, oversized, io(Int32) }

    private static func leaf(_ path: URL) throws -> String {
        guard path.isFileURL, !path.path.contains("\0"), path.path != "/" else { throw Failure.unsafePath }
        let name=path.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { throw Failure.unsafePath }
        return name
    }
    private static func checked(_ result: Int32) throws {
        guard result == 0 else { throw Failure.io(errno) }
    }
    private static func directory(_ path: URL, requirePrivate: Bool) throws -> Int32 {
        guard path.isFileURL, !path.path.contains("\0") else { throw Failure.unsafePath }
        let fd=open(path.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard fd>=0 else { throw Failure.io(errno) }
        do {
            var info=stat();try checked(fstat(fd,&info))
            guard (info.st_mode & S_IFMT)==S_IFDIR, info.st_uid==getuid(),
                  !requirePrivate || (info.st_mode & 0o7777)==0o700 else { throw Failure.unsafeDirectory }
            return fd
        } catch { close(fd);throw error }
    }
    /// Creates/repairs only this owned leaf. Its parent must already exist.
    public static func ensurePrivateDirectory(_ path: URL) throws {
        let name=try leaf(path)
        let parent=try directory(path.deletingLastPathComponent(),requirePrivate:false)
        defer { close(parent) }
        if mkdirat(parent,name,0o700) != 0 && errno != EEXIST { throw Failure.io(errno) }
        let fd=openat(parent,name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC)
        guard fd>=0 else { throw Failure.io(errno) }
        defer { close(fd) }
        var info=stat();try checked(fstat(fd,&info))
        guard (info.st_mode & S_IFMT)==S_IFDIR, info.st_uid==getuid() else { throw Failure.unsafeDirectory }
        try checked(fchmod(fd,0o700))
    }
    private static func validate(_ info: stat) throws {
        guard (info.st_mode & S_IFMT)==S_IFREG, info.st_uid==getuid(), info.st_nlink==1 else { throw Failure.unsafeFile }
    }
    /// Validate without following the leaf, including prior atomic-write targets.
    private static func existing(_ parent: Int32, _ name: String) throws -> Bool {
        var info=stat()
        if fstatat(parent,name,&info,AT_SYMLINK_NOFOLLOW) != 0 {
            if errno==ENOENT { return false }
            throw Failure.io(errno)
        }
        try validate(info);return true
    }
    /// Atomic replacement in an already-private, owned parent. No pixel dumping.
    public static func writeData(_ data: Data, to path: URL) throws {
        let name=try leaf(path), parent=try directory(path.deletingLastPathComponent(),requirePrivate:true)
        defer { close(parent) }
        _=try existing(parent,name)
        let temporary=".quad-"+UUID().uuidString
        let fd=openat(parent,temporary,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else { throw Failure.io(errno) }
        defer { close(fd);unlinkat(parent,temporary,0) }
        try checked(fchmod(fd,0o600))
        try data.withUnsafeBytes { bytes in
            var offset=0
            while offset<bytes.count {
                let count=Darwin.write(fd,bytes.baseAddress!.advanced(by:offset),bytes.count-offset)
                if count<0 && errno==EINTR { continue }
                guard count>0 else { throw Failure.io(count<0 ? errno : EIO) }
                offset+=count
            }
        }
        try checked(fsync(fd))
        _=try existing(parent,name)
        try checked(renameat(parent,temporary,parent,name))
    }
    /// Owned single-link regular files only. Limits apply even if a file grows.
    public static func readData(_ path: URL, maxBytes: Int = 1_048_576) throws -> Data {
        guard maxBytes>=0 else { throw Failure.oversized }
        let name=try leaf(path), parent=try directory(path.deletingLastPathComponent(),requirePrivate:false)
        defer { close(parent) }
        let fd=openat(parent,name,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC)
        guard fd>=0 else { throw Failure.io(errno) }
        defer { close(fd) }
        var info=stat();try checked(fstat(fd,&info));try validate(info)
        guard info.st_size>=0, info.st_size<=maxBytes else { throw Failure.oversized }
        var result=Data(),buffer=[UInt8](repeating:0,count:8192)
        while true {
            let count=buffer.withUnsafeMutableBytes { Darwin.read(fd,$0.baseAddress!,$0.count) }
            if count<0 && errno==EINTR { continue }
            guard count>=0 else { throw Failure.io(errno) }
            if count==0 { return result }
            guard count<=maxBytes-result.count else { throw Failure.oversized }
            result.append(contentsOf:buffer.prefix(count))
        }
    }
    /// Append-only log, repairing this file's mode only; never follows links.
    public static func privateLog(_ path: URL) throws -> FileHandle {
        let name=try leaf(path), parent=try directory(path.deletingLastPathComponent(),requirePrivate:true)
        defer { close(parent) }
        _=try existing(parent,name)
        let fd=openat(parent,name,O_WRONLY|O_APPEND|O_CREAT|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard fd>=0 else { throw Failure.io(errno) }
        do {
            var info=stat();try checked(fstat(fd,&info));try validate(info)
            try checked(fchmod(fd,0o600))
            return FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        } catch { close(fd);throw error }
    }
    public static func write(_ object: [String:Any], to path: URL) throws {
        try writeData(JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]),to:path)
    }
    public static func read(_ path: URL) -> [String:Any]? {
        guard let data=try? readData(path) else { return nil }
        return (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
    }
    public static func touch(_ path: URL) throws { try writeData(Data(),to:path) }

    /// Rotation is descriptor-relative under the same private-parent boundary.
    fileprivate static func rotate(_ path: URL) throws {
        let name=try leaf(path), parent=try directory(path.deletingLastPathComponent(),requirePrivate:true)
        defer { close(parent) }
        let names=[name,name+".1",name+".2"]
        for entry in names where try existing(parent,entry) {
            let fd=openat(parent,entry,O_WRONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC)
            guard fd>=0 else { throw Failure.io(errno) }
            do {
                var info=stat();try checked(fstat(fd,&info));try validate(info);try checked(fchmod(fd,0o600))
                close(fd)
            } catch { close(fd);throw error }
        }
        if try existing(parent,names[2]) { try checked(unlinkat(parent,names[2],0)) }
        if try existing(parent,names[1]) { try checked(renameat(parent,names[1],parent,names[2])) }
        if try existing(parent,name) { try checked(renameat(parent,name,parent,names[1])) }
    }
}

/// One serial owner per log. Three ~8 MiB files; individual records are bounded.
public final class NativeEventLog {
    let path: URL
    private var handle: FileHandle
    private var bytes: UInt64
    public init(_ path: URL) throws {
        self.path=path
        handle=try NativeFiles.privateLog(path)
        bytes=try handle.seekToEnd()
    }
    public func write(_ event: [String:Any]) throws {
        var row=event;row["unix"]=Date().timeIntervalSince1970
        let data=try JSONSerialization.data(withJSONObject:row,options:[.sortedKeys])+Data([10])
        guard data.count<=1_048_576 else { throw NativeFiles.Failure.oversized }
        if bytes>UInt64(8*1024*1024-data.count) {
            try handle.close()
            try NativeFiles.rotate(path)
            handle=try NativeFiles.privateLog(path);bytes=0
        }
        try handle.write(contentsOf:data);bytes+=UInt64(data.count)
    }
    deinit { try? handle.close() }
}
