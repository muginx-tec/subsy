#if DEBUG
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Oyunun görüntüsünü ve sesini videoya yazar (yalnız deneme derlemesi, 2026-12-01; Selim: "PlayStation'ı sen al, ben tablette
/// ekran kaydı başlatayım", "PS'deki sesi de kaydedersen çok iyi olur"). Altyazı ekranı açıkken kaydeder, kapanınca bitirir.
/// Görüntü PS5'ten gelen çözülmüş kare (720p), ses Chiaki'nin çözdüğü PCM (ChiakiAudioOutputIOS kancası).
/// Dosya: Documents/oyun_video/<saat>.mp4, en çok 6 dakika.
final class OyunKaydedici {
    static let shared = OyunKaydedici()
    private let kuyruk = DispatchQueue(label: "oyun.kayit")
    private var yazici: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var ses: AVAssetWriterInput?
    private var baslangic: CMTime?
    private var sesBicimi: CMAudioFormatDescription?
    private var sesBicimKanal: UInt32 = 0, sesBicimHiz: UInt32 = 0
    private var acik = false
    private var sonKare = CMTime.zero

    func baslat() {
        kuyruk.async {
            guard !self.acik else { return }
            self.acik = true
            self.yazici = nil; self.baslangic = nil
            subsy_ses_kancasi = { buf, ornek, kanal, hiz in
                guard let buf else { return }
                OyunKaydedici.shared.sesGeldi(buf, ornek: ornek, kanal: kanal, hiz: hiz)
            }
        }
    }

    func bitir() {
        subsy_ses_kancasi = nil
        kuyruk.async {
            guard self.acik else { return }
            self.acik = false
            guard let y = self.yazici else { return }
            self.video?.markAsFinished(); self.ses?.markAsFinished()
            y.finishWriting { }
            self.yazici = nil
        }
    }

    /// Çözücünün iş parçacığından her karede.
    func kare(_ buffer: CVPixelBuffer) {
        let zaman = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: 600)
        kuyruk.async {
            guard self.acik else { return }
            if self.yazici == nil { self.kur(genislik: CVPixelBufferGetWidth(buffer), yukseklik: CVPixelBufferGetHeight(buffer), zaman: zaman) }
            guard let y = self.yazici, y.status == .writing, let b = self.baslangic,
                  let v = self.video, v.isReadyForMoreMediaData, zaman > self.sonKare else { return }
            let t = zaman - b
            if t.seconds > 360 { self.bitirIcinden(); return }
            self.adaptor?.append(buffer, withPresentationTime: t)
            self.sonKare = zaman
        }
    }

    private func bitirIcinden() {
        acik = false
        subsy_ses_kancasi = nil
        video?.markAsFinished(); ses?.markAsFinished()
        yazici?.finishWriting { }
        yazici = nil
    }

    private func kur(genislik: Int, yukseklik: Int, zaman: CMTime) {
        guard let kok = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let klasor = kok.appendingPathComponent("oyun_video", isDirectory: true)
        try? FileManager.default.createDirectory(at: klasor, withIntermediateDirectories: true)
        let f = DateFormatter(); f.dateFormat = "HHmmss"
        let url = klasor.appendingPathComponent("oyun_\(f.string(from: Date())).mp4")
        guard let y = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: genislik, AVVideoHeightKey: yukseklik,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000]])
        v.expectsMediaDataInRealTime = true
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
        a.expectsMediaDataInRealTime = true
        guard y.canAdd(v), y.canAdd(a) else { return }
        y.add(v); y.add(a)
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: nil)
        guard y.startWriting() else { return }
        y.startSession(atSourceTime: .zero)
        yazici = y; video = v; ses = a; baslangic = zaman; sonKare = .zero
    }

    /// Chiaki'nin iş parçacığından: araya alınan PCM (int16, kanallar iç içe).
    func sesGeldi(_ buf: UnsafePointer<Int16>, ornek: Int, kanal: UInt32, hiz: UInt32) {
        guard kanal > 0, hiz > 0, ornek > 0 else { return }
        let zaman = CMTime(seconds: CACurrentMediaTime(), preferredTimescale: 48000)
        let veri = Data(bytes: buf, count: ornek * Int(kanal) * 2)
        kuyruk.async {
            guard self.acik, let y = self.yazici, y.status == .writing, let b = self.baslangic,
                  let a = self.ses, a.isReadyForMoreMediaData else { return }
            let t = zaman - b
            guard t.seconds >= 0 else { return }
            if self.sesBicimi == nil || self.sesBicimKanal != kanal || self.sesBicimHiz != hiz {
                var asbd = AudioStreamBasicDescription(mSampleRate: Float64(hiz), mFormatID: kAudioFormatLinearPCM,
                    mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
                    mBytesPerPacket: 2 * kanal, mFramesPerPacket: 1, mBytesPerFrame: 2 * kanal,
                    mChannelsPerFrame: kanal, mBitsPerChannel: 16, mReserved: 0)
                var fd: CMAudioFormatDescription?
                CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil,
                                               magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &fd)
                self.sesBicimi = fd; self.sesBicimKanal = kanal; self.sesBicimHiz = hiz
            }
            guard let fd = self.sesBicimi else { return }
            var blok: CMBlockBuffer?
            let boy = veri.count
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: boy, blockAllocator: nil,
                                               customBlockSource: nil, offsetToData: 0, dataLength: boy, flags: 0, blockBufferOut: &blok)
            guard let blok else { return }
            veri.withUnsafeBytes { p in _ = CMBlockBufferReplaceDataBytes(with: p.baseAddress!, blockBuffer: blok, offsetIntoDestination: 0, dataLength: boy) }
            var ornekTampon: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: blok, formatDescription: fd,
                sampleCount: ornek, presentationTimeStamp: t, packetDescriptions: nil, sampleBufferOut: &ornekTampon)
            if let ornekTampon { a.append(ornekTampon) }
        }
    }
}
#endif
