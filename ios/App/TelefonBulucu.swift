import CoreImage
import CoreVideo
import Foundation
import Vision

/// Oyundaki telefonu (ya da not, mektup gibi yazılı paneli) bütün ekranda bulur; ikinci okuma alanı elle işaretlenmez
/// (2026-12-01; Selim: "işarete bakmayalım artık tüm ekranda bakalım", "arabaya bindim telefon
/// başka yerde çıktı, okumadı"). Ölçümden (alan3/liste.tsv, GTA 6): telefon her yerde dik bir dikdörtgen, ekranın ~%12-15'i,
/// içinde birkaç satır yazı; yanlış adaylar yatay ve küçüktü (PS5'in bildirim kutusu, görev kutusu).
/// Kural: her yönde dikdörtgen (kare şart değil), ekranın en az %6'sı, içinde en az 2 satır yazı, altyazı kutusunun dışında. Bulucu her karede bulamıyor
/// (yaklaşık yarısında), bu yüzden son bulunan yer 3 sn hatırlanır. Oyuna bakmaz.
final class TelefonBulucu {
    private var son = 0.0
    private var sonBulunan: (Kutu, Double)?

    /// Okuma kuyruğunda çağrılır. Telefonun yeri (alan biçiminde) ya da nil.
    func bul(_ buffer: CVPixelBuffer, ci: CIContext) -> Kutu? {
        let simdi = Date().timeIntervalSince1970
        if simdi - son < 0.5 { return hatirlanan(simdi) }
        son = simdi

        let tam = CIImage(cvPixelBuffer: buffer)
        let ext = tam.extent
        guard ext.width > 10 else { return nil }
        let olcek = min(1, 960 / ext.width)
        let kucuk = tam.transformed(by: CGAffineTransform(scaleX: olcek, y: olcek))
        
        let dik = VNDetectRectanglesRequest()
        dik.minimumSize = 0.1
        dik.maximumObservations = 10
        dik.minimumConfidence = 0.4
        dik.minimumAspectRatio = 0.15
        dik.maximumAspectRatio = 1.0
        dik.quadratureTolerance = 30
        let yazi = VNRecognizeTextRequest()
        yazi.recognitionLevel = .fast
        yazi.recognitionLanguages = ["en-US"]
        yazi.minimumTextHeight = 0.012
        try? VNImageRequestHandler(ciImage: kucuk, options: [.ciContext: ci]).perform([dik, yazi])
        let merkezler = (yazi.results ?? []).map { CGPoint(x: $0.boundingBox.midX, y: $0.boundingBox.midY) }

        let a = Kutu.kayitli
        let altyazi = CGRect(x: a.cx - a.w / 2, y: a.cy - a.h / 2, width: a.w, height: a.h)
        func uygun(_ b: CGRect) -> Bool {
            // Yön şartı yok (Selim: "başka oyunda bir mektup bir kare kaçar, belli bir boyutun üstündeki kareleri okuyacağız"):
            // dik telefon da yatay mektup da olur. Yalnız altyazı kutusunun içindeki dikdörtgen (altyazının kendi zemini) sayılmaz.
            let buyuk: Bool = b.width * b.height >= 0.06                               // ekranın en az %6'sı
            let yazili: Bool = merkezler.filter { b.contains($0) }.count >= 2         // içinde en az 2 satır yazı
            let kes = b.intersection(altyazi)
            let altyazidaPay: CGFloat = kes.isNull ? 0 : (kes.width * kes.height) / (b.width * b.height)
            return buyuk && yazili && altyazidaPay < 0.5
        }
        let kutular: [CGRect] = (dik.results ?? []).map(\.boundingBox)
        let aday: CGRect? = kutular.filter(uygun).max { $0.width * $0.height < $1.width * $1.height }

        if let b = aday {
            // Biraz pay: telefon elde sallanıyor, kenardaki satır kesilmesin.
            let p: CGFloat = 0.02
            let k = Kutu(cx: Double(b.midX), cy: Double(b.midY), h: Double(b.height + 2 * p), w: Double(b.width + 2 * p))
            sonBulunan = (k, simdi)
            return k
        }
        return hatirlanan(simdi)
    }

    /// İçerik hâlâ okunuyor (mesaj açık): bulucu dikdörtgeni kaçırsa da son yer geçerli kalır
    /// (Selim: "ara sıra pencere kapanıp geri geliyor, aslında oyunda mesaj açık").
    func uzat() {
        if let (k, _) = sonBulunan { sonBulunan = (k, Date().timeIntervalSince1970) }
    }

    private func hatirlanan(_ simdi: Double) -> Kutu? {
        guard let (k, t) = sonBulunan, simdi - t < 3 else { return nil }
        return k
    }
}
