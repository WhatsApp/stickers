//
// Copyright (c) Meta Platforms, Inc. and affiliates.
// All rights reserved.
//
// This source code is licensed under the BSD-style license found in the
// LICENSE file in the root directory of this source tree.
//

import AVFoundation

/**
 *  Represents the two supported formats for sticker sounds: Opus audio in an Ogg container (.opus)
 *  and AAC audio in an MP4 container (.m4a).
 */
enum SoundDataExtension: String {
    case opus = "opus"
    case m4a = "m4a"
}

/**
 *  Stores the optional sound of a sticker. WhatsApp receives the sound as base64-encoded bytes in the
 *  sticker's `sound_data` field. If any sound in a pack fails WhatsApp's checks, WhatsApp rejects the
 *  whole pack, so the checks below mirror them.
 */
class SoundData {
    let data: Data
    let type: SoundDataExtension
    let durationMS: Double

    var bytesSize: Int64 {
        return Int64(data.count)
    }

    private init(data: Data, type: SoundDataExtension, durationMS: Double) {
        self.data = data
        self.type = type
        self.durationMS = durationMS
    }

    /**
     *  Loads a sticker sound from the app bundle and checks it.
     *
     *  - Parameter filename: name of the sound in the bundle, including extension. Must be either opus or m4a.
     *
     *  - Throws:
     - .fileNotFound if the file has not been found
     - All exceptions from soundDataIfCompliant(rawData:extensionType:)
     */
    static func soundDataIfCompliant(contentsOfFile filename: String) throws -> SoundData {
        let fileExtension: String = (filename as NSString).pathExtension.lowercased()
        guard let type = SoundDataExtension(rawValue: fileExtension) else {
            throw StickerPackError.unsupportedSoundFormat(fileExtension)
        }

        let resourceName: String = (filename as NSString).deletingPathExtension
        guard let path = Bundle.main.path(forResource: resourceName, ofType: fileExtension) else {
            throw StickerPackError.fileNotFound
        }

        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try soundDataIfCompliant(rawData: data, extensionType: type)
    }

    /**
     *  Checks raw sticker sound data.
     *
     *  - Parameter rawData: the sound file's bytes
     *  - Parameter extensionType: the sound's format, or nil to detect it from the bytes
     *
     *  - Throws:
     - .invalidSound if the data is empty, is not the declared format, or its duration can't be read
     - .unsupportedSoundFormat if the data is neither Ogg Opus nor M4A
     - .soundTooBig if the sound is above the supported limit (1,000,000 bytes)
     - .soundTooLong if the sound is longer than the supported duration
     - .soundHasEditList if an M4A sound contains an edit list
     */
    static func soundDataIfCompliant(rawData: Data, extensionType: SoundDataExtension? = nil) throws -> SoundData {
        guard !rawData.isEmpty else {
            throw StickerPackError.invalidSound
        }

        guard rawData.count <= Limits.MaxSoundFileSize else {
            throw StickerPackError.soundTooBig(Int64(rawData.count))
        }

        guard let detectedType = detectType(of: rawData) else {
            throw StickerPackError.unsupportedSoundFormat(extensionType?.rawValue ?? "unknown")
        }

        if let extensionType = extensionType, extensionType != detectedType {
            throw StickerPackError.invalidSound
        }

        // WhatsApp can't measure the duration of an M4A with an edit list, so it rejects the pack.
        if detectedType == .m4a && mp4HasEditList(rawData) {
            throw StickerPackError.soundHasEditList
        }

        let durationMS: Double?
        switch detectedType {
        case .opus:
            durationMS = oggOpusDurationMS(of: rawData)
        case .m4a:
            durationMS = m4aDurationMS(of: rawData)
        }

        guard let durationMS = durationMS, durationMS > 0 else {
            throw StickerPackError.invalidSound
        }

        guard durationMS <= Double(Limits.MaxSoundDurationMS) else {
            throw StickerPackError.soundTooLong(durationMS)
        }

        if rawData.count > Limits.RecommendedMaxSoundFileSize {
            print("Sticker sound is \(rawData.count / 1024) KB. Keep sounds at or below \(Limits.RecommendedMaxSoundFileSize / 1024) KB to keep the pasteboard payload small.")
        }

        return SoundData(data: rawData, type: detectedType, durationMS: durationMS)
    }

    // MARK: - Format detection

    private static func detectType(of data: Data) -> SoundDataExtension? {
        let bytes = [UInt8](data.prefix(36))
        // Ogg Opus: an Ogg page ("OggS") whose first packet is the Opus identification header ("OpusHead").
        if bytes.count >= 36 && matches(bytes, at: 0, ascii: "OggS") && matches(bytes, at: 28, ascii: "OpusHead") {
            return .opus
        }
        // M4A: an MP4 file starts with an "ftyp" box.
        if bytes.count >= 12 && matches(bytes, at: 4, ascii: "ftyp") {
            return .m4a
        }
        return nil
    }

    private static func matches(_ bytes: [UInt8], at offset: Int, ascii: String) -> Bool {
        let expected = Array(ascii.utf8)
        guard bytes.count >= offset + expected.count else { return false }
        return Array(bytes[offset..<(offset + expected.count)]) == expected
    }

    // MARK: - MP4 boxes

    private static func mp4HasEditList(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        guard let moov = findBox(in: bytes, from: 0, to: bytes.count, type: "moov") else { return false }
        var offset = moov.lowerBound
        while offset < moov.upperBound, let trak = findBox(in: bytes, from: offset, to: moov.upperBound, type: "trak") {
            if findBox(in: bytes, from: trak.lowerBound, to: trak.upperBound, type: "edts") != nil {
                return true
            }
            offset = trak.upperBound
        }
        return false
    }

    /// The payload range of the first box of `type` among the boxes in `bytes[start..<end]`, or nil.
    private static func findBox(in bytes: [UInt8], from start: Int, to end: Int, type: String) -> Range<Int>? {
        var offset = start
        while offset + 8 <= end {
            var size = Int(readUInt32(bytes, offset))
            var headerSize = 8
            if size == 1 {
                guard offset + 16 <= end else { return nil }
                let largeSize = (UInt64(readUInt32(bytes, offset + 8)) << 32) | UInt64(readUInt32(bytes, offset + 12))
                guard largeSize <= UInt64(end - offset) else { return nil }
                size = Int(largeSize)
                headerSize = 16
            } else if size == 0 {
                size = end - offset
            }
            guard size >= headerSize, offset + size <= end else { return nil }
            if matches(bytes, at: offset + 4, ascii: type) {
                return (offset + headerSize)..<(offset + size)
            }
            offset += size
        }
        return nil
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        return (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16) | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    // MARK: - Duration

    /**
     *  The duration of an Ogg Opus file: the granule position of its last page, less the pre-skip
     *  in its OpusHead, at Opus's 48 kHz.
     */
    private static func oggOpusDurationMS(of data: Data) -> Double? {
        let bytes = [UInt8](data)
        guard bytes.count >= 47 else { return nil }
        let preSkip = UInt64(bytes[38]) | (UInt64(bytes[39]) << 8)

        var index = bytes.count - 27
        while index >= 0 {
            if matches(bytes, at: index, ascii: "OggS") {
                var granulePosition: UInt64 = 0
                for byteIndex in (0..<8).reversed() {
                    granulePosition = (granulePosition << 8) | UInt64(bytes[index + 6 + byteIndex])
                }
                guard granulePosition != UInt64.max, granulePosition > preSkip else { return nil }
                return Double(granulePosition - preSkip) * 1000 / 48000
            }
            index -= 1
        }
        return nil
    }

    private static func m4aDurationMS(of data: Data) -> Double? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(SoundDataExtension.m4a.rawValue)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try data.write(to: url)
            let audioFile = try AVAudioFile(forReading: url)
            let sampleRate = audioFile.fileFormat.sampleRate
            guard sampleRate > 0, audioFile.length > 0 else { return nil }
            return Double(audioFile.length) * 1000 / sampleRate
        } catch {
            return nil
        }
    }
}
