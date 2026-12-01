#if DEBUG
import Foundation

/// Tanıtım videosu için zamanlı canlandırma (yalnız deneme derlemesi, 2026-12-01; Selim: "tablet kısımlarını ben video
/// çekmeden 4-5 dil için üretebilir misin"). `-altyaziOnizleme -senaryo <json yolu>` ile açılınca altyazı ekranı dosyadaki
/// replikleri ve telefon panelini verilen saniyelerde gösterir; konsol ve çeviri çalışmaz. Dosyayı tasarim/video/senaryo.py üretir.
enum Senaryo {
    struct Olay: Decodable {
        let t: Double
        let tur: String                     // replik, bekle (panel yükleniyor), panel, kapat
        var konusan: String?
        var renk: Int?
        var metin: String?
        var bloklar: [Blok]?
    }
    struct Blok: Decodable { let ad: String?; let govde: String; let ceviri: String? }

    static var yol: String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-senaryo"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
    static var acik: Bool { yol != nil }

    @MainActor static func oynat(_ konsol: Konsol) async {
        guard let yol, let veri = FileManager.default.contents(atPath: yol),
              let olaylar = try? JSONDecoder().decode([Olay].self, from: veri) else { return }
        konsol.satirlar = []; konsol.durum = .bagli; konsol.cevirmen = "bulut"
        let bas = Date()
        var id = 0
        for o in olaylar {
            while Date().timeIntervalSince(bas) < o.t {
                ProMagaza.shared.denemeBitis = .distantFuture      // sunucu cevabı geri almasın
                konsol.durum = .bagli; konsol.cevirmen = "bulut"
                try? await Task.sleep(for: .milliseconds(10))
            }
            switch o.tur {
            case "replik":
                id += 1
                konsol.satirlar.append(.init(id: id, konusan: o.konusan, metin: o.metin ?? "", renk: o.renk ?? 0))
            case "bekle": Alan2Ceviri.shared.senaryo(nil)
            case "panel": Alan2Ceviri.shared.senaryo((o.bloklar ?? []).enumerated().map {
                EkranBlok(id: "\($0.offset)", ad: $0.element.ad, govde: $0.element.govde, ceviri: $0.element.ceviri) })
            default: Alan2Ceviri.shared.kapat(); Alan2Ceviri.shared.senaryo([])
            }
        }
    }
}
#endif
