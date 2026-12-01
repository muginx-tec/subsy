import CoreImage
import CoreVideo
import Foundation
import Vision

/// Kutu yakala: bulunan yazılı kutunun (telefon, mektup, not) içini okur, satırları Alan2Ceviri'ye verir. Okuma kuyruğunda çağrılır.
final class Alan2Okuyucu {
    private var sonOkuma = 0.0
    /// Okunan alanda hâlâ ekran yazısı var: bulucu bu karede dikdörtgeni bulamasa da yer korunur.
    var ekranGordu: (() -> Void)?

    func oku(_ buffer: CVPixelBuffer, kutu: Kutu, ci: CIContext) {
        let simdi = Date().timeIntervalSince1970
        guard simdi - sonOkuma >= 0.5 else { return }
        sonOkuma = simdi
        let image = MetinOkuyucu.kutu(of: buffer, box: kutu)
        guard image.extent.width > 10, image.extent.height > 10 else { return }
        let istek = VNRecognizeTextRequest()
        istek.recognitionLevel = .accurate
        istek.recognitionLanguages = ["en-US"]
        istek.usesLanguageCorrection = true
        istek.minimumTextHeight = 0.015
        try? VNImageRequestHandler(ciImage: image, options: [.ciContext: ci]).perform([istek])
        let satirlar: [(String, CGRect, CGPoint)] = (istek.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first, t.confidence >= 0.3 else { return nil }
            let s = t.string.trimmingCharacters(in: .whitespacesAndNewlines)
            return s.count >= 2 ? (s, o.boundingBox, o.topLeft) : nil
        }.sorted { abs($0.1.midY - $1.1.midY) > 0.02 ? $0.1.midY > $1.1.midY : $0.1.minX < $1.1.minX }
        if Alan2Ceviri.ekranYazisiMi(satirlar) { ekranGordu?() }
        DispatchQueue.main.async { Alan2Ceviri.shared.okundu(satirlar) }
    }
}
