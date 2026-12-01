import CoreGraphics
import Foundation

/// İkinci okuma alanının çevirisi (2026-12-01; Selim: "2 alanın çevirisini kur, alt yazı gibi
/// olmamalı, ayrım olmalı"). Oyundaki telefon, not, mektup gibi ekran yazıları altyazı gibi tek cümle sayılmaz:
///  1. Satırlar aralarındaki boşluğa göre öbeklere ayrılır (mesaj listesinde her öbek: ad + önizleme).
///  2. Öbeğin ilk satırı kısa ve noktalamasızsa ad/başlık sayılır, çevrilmez; gövde ayrı çevrilir.
///  3. Titreme: her öbek noktalamasız karşılaştırılır; ancak art arda iki okumada görülen öbek gösterilir,
///     çevirisi hafızada tutulur, yalnız gerçekten yeni öbek çevrilir.
/// Altyazı ekranında ayrı bir panelde görünür (KonsolAltyaziView.ekranPaneli).
struct EkranBlok: Identifiable, Equatable {
    let id: String          // noktalamasız anahtar
    let ad: String?         // ad ya da başlık (çevrilmez)
    let govde: String       // İngilizce gövde
    var ceviri: String?
}

@MainActor
final class Alan2Ceviri: ObservableObject {
    static let shared = Alan2Ceviri()
    @Published private(set) var bloklar: [EkranBlok] = [] { didSet { durum() } }

    /// Yeni ekran doğrulanmayı ya da çeviri bekliyor: panelde yükleniyor işareti (Selim: "biraz bekleme oluyor, loading işareti").
    @Published private(set) var bekliyor = false
    /// Gösterilen ekran gerçekten değişince artar; panelin kayması yalnız o zaman başa döner.
    @Published private(set) var ekranNo = 0
    private var adayTekrar = 0
    private var aday: [String] = [] { didSet { durum() } }
    private var hafiza: [String: String] = [:]      // anahtar -> çeviri
    private var cevriliyor: Set<String> = [] { didSet { durum() } }
    private var sonDolu = Date.distantPast
    private var sonDil = ""

    // MARK: Okuma kuyruğundan gelen satırlar

    /// Alan2Olcum her okumada çağırır: metin + Vision kutusu (alttan, 0-1), yukarıdan aşağı sıralı.
    /// Panel ancak aynı öbek düzeni art arda iki okumada görülünce değişir (2026-12-01, Selim: "ara sıra değişiyor":
    /// sohbet balonlarında yan yana iki satırın sırası okumadan okumaya yer değiştiriyor, "Map Pin Expired i" gibi kırıntılar).
    func okundu(_ satirlar: [(String, CGRect, CGPoint)]) {
        // Dünya yazısı (tabela, plaka, dükkân adı) panel açmasın: ekran yazısı sayılmak için en az iki cümle satırı.
        let gruplar = Self.ekranYazisiMi(satirlar) ? Self.grupla(satirlar) : []
        let simdi = Date()
        // Dil değişince eski çeviriler (başka dilde) kullanılmasın: hafıza ve panel sıfırlanır.
        if Diller.secili.kod != sonDil { sonDil = Diller.secili.kod; hafiza = [:]; bloklar = []; aday = [] }
        if gruplar.isEmpty {
            // Telefon kapandı: 2 sn boş kalırsa panel kalkar.
            if simdi.timeIntervalSince(sonDolu) > 3 { if !bloklar.isEmpty { bloklar = [] }; if !aday.isEmpty { aday = [] } }
            return
        }
        sonDolu = simdi
        let yeni = gruplar.map(\.id)
        if Self.ayniDuzen(yeni, bloklar.map(\.id)) {
            aday = []   // gösterilen ekranın başka okunuşu: dokunma
        } else if Self.ayniDuzen(yeni, aday) {
            // Ekranın çoğu aynıysa (tek bir kırıntı girip çıktı) hemen yeniden kurulmaz: 4 okuma (2 sn) ister. Başka ekransa 2 okuma yeter
            // (Selim, 2026-12-01: "çeviri değişip duruyor"; beğeni sayısı "O1K D7" diye okununca panel baştan kuruluyordu).
            adayTekrar += 1
            let ayniEkran = Self.ortusme(yeni, bloklar.map(\.id)) >= 0.6
            if ayniEkran && adayTekrar < 3 { return }
            if !ayniEkran { ekranNo += 1 }
            bloklar = gruplar.map { g in var g = g; g.ceviri = hafizadaBul(g.id).flatMap { hafiza[$0] }; return g }
            aday = []
        } else {
            aday = yeni
            adayTekrar = 0
            // Düzen doğrulanmayı beklerken çeviri şimdiden başlar (Selim: "news'e girdim, çeviri baya geç geldi"):
            // iki okuma (~1 sn) ile çeviri (~1 sn) üst üste biner, sırayla değil.
            // Yalnız gerçekten yeni ekranda (gösterilenle öbeklerin yarısından azı tutuyorsa); aynı ekranın okuma oynaması
            // boşuna çevrilmez.
            let tutan = yeni.filter { y in bloklar.contains { Self.benzer($0.id, y) } }.count
            if tutan * 2 < yeni.count && Self.izinli {
                for g in gruplar where !g.govde.isEmpty && hafizadaBul(g.id) == nil && !cevriliyor.contains(g.id) { cevir(g) }
            }
            return
        }
        // Pro'ya özel (Selim, 2026-12-01): Pro / deneme yoksa çevrilmez; panel bulanık açılır, üstünde Pro kartı.
        guard Self.izinli else { return }
        for b in bloklar where b.ceviri == nil && !b.govde.isEmpty && !cevriliyor.contains(b.id) { cevir(b) }
    }

    /// İki listenin örtüşmesi (0-1): benzeri bulunan öbekler / uzun listenin boyu.
    nonisolated static func ortusme(_ a: [String], _ b: [String]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let tutan = min(a.filter { x in b.contains { benzer(x, $0) } }.count, b.filter { x in a.contains { benzer(x, $0) } }.count)
        return Double(tutan) / Double(max(a.count, b.count))
    }

    /// İki öbek listesi aynı ekran mı: sayıları aynı ve her öbeğin benzeri öbür listede var (sıra önemsiz).
    nonisolated static func ayniDuzen(_ a: [String], _ b: [String]) -> Bool {
        guard !a.isEmpty, a.count == b.count else { return false }
        return a.allSatisfy { x in b.contains { benzer(x, $0) } } && b.allSatisfy { x in a.contains { benzer(x, $0) } }
    }

    #if DEBUG
    /// Deneme: "-ekranOnizleme" ile panel örnek mesajlarla açılır (konsolsuz görünüş denemesi; uydurma mesajlar).
    func onizlemeyiYukle() {
        guard ProcessInfo.processInfo.arguments.contains("-ekranOnizleme") else { return }
        bloklar = [EkranBlok(id: "a", ad: "Messages", govde: "", ceviri: nil),
                   EkranBlok(id: "b", ad: "Alex", govde: "Meet me at the docks tonight.", ceviri: "Bu gece limanda buluşalım."),
                   EkranBlok(id: "c", ad: "Sam", govde: "Did you get the package?", ceviri: "Paketi aldın mı?")]
    }

    /// Tanıtım canlandırması (Senaryo): nil = yükleniyor, dizi = kartlar, boş = panel kapalı.
    func senaryo(_ yeni: [EkranBlok]?) {
        if let yeni { bloklar = yeni } else { bloklar = []; bekliyor = true }
    }
    #endif

    /// Kutu yakala Pro'ya özel: abonelik ya da deneme süresi.
    static var izinli: Bool { ProMagaza.shared.aktif }

    /// Kutu yakala kapatılınca panel hemen kalkar.
    func kapat() { bloklar = []; aday = [] }

    private func durum() {
        // Yalnız kullanıcının beklediği şey için: panel boşken yeni ekran, ya da gösterilen öbeğin çevirisi.
        // Arka plandaki okuma oynaması (aday) ve önden çeviri işareti döndürmez (Selim: "sürekli çevirmeye çalışıyor").
        let b = bloklar.isEmpty ? !aday.isEmpty : Self.izinli && bloklar.contains { $0.ceviri == nil && !$0.govde.isEmpty }
        if b != bekliyor { bekliyor = b }
    }

    private func hafizadaBul(_ anahtar: String) -> String? {
        if hafiza[anahtar] != nil { return anahtar }
        return hafiza.keys.first { Self.benzer($0, anahtar) }
    }

    /// Noktalamasız iki anahtar aynı öbeğin okunuşu mu: biri öbürünü içeriyor ve fark küçük ("I dunno" / "dunno").
    nonisolated static func benzer(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let sinir = max(3, min(a.count, b.count) / 8)
        guard abs(a.count - b.count) <= sinir else { return false }
        if a.contains(b) || b.contains(a) { return true }
        return mesafe(Array(a.utf8), Array(b.utf8), sinir: sinir) <= sinir
    }

    /// Düzenleme uzaklığı, sınırı aşınca erken biter (haber kartında her okumada başka okunan "1a / m9g / 185" kırıntısı).
    nonisolated static func mesafe(_ a: [UInt8], _ b: [UInt8], sinir: Int) -> Int {
        if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
        var onceki = Array(0...b.count), simdi = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            simdi[0] = i
            var enAz = i
            for j in 1...b.count {
                simdi[j] = min(onceki[j] + 1, simdi[j - 1] + 1, onceki[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                enAz = min(enAz, simdi[j])
            }
            if enAz > sinir { return enAz }
            swap(&onceki, &simdi)
        }
        return onceki[b.count]
    }

    private func cevir(_ b: EkranBlok) {
        cevriliyor.insert(b.id)
        Task { @MainActor in
            var sonuc: String?
            if CloudTranslator.enabled && CloudTranslator.configured {
                do { sonuc = try await CloudTranslator.translate(b.govde, previous: []).0 }
                catch let e as CloudTranslator.Failure where e.message == "atla" { sonuc = b.govde }
                catch { sonuc = nil }
            }
            if sonuc == nil { sonuc = try? await Pipeline.main?.translator.translate(Phrasebook.normalize(b.govde)) }
            cevriliyor.remove(b.id)
            let t = sonuc ?? b.govde
            hafiza[b.id] = t
            if let i = bloklar.firstIndex(where: { Self.benzer($0.id, b.id) }) { bloklar[i].ceviri = t }
        }
    }

    // MARK: Öbeklere ayırma

    /// Okuma çöpü ve arayüz kırıntısı: saat, derece, tek işaret. Baştaki tek işaret ("* Suggested", "® Suggested") atılır.
    nonisolated static func temizle(_ s: String) -> String? {
        var t = s.trimmingCharacters(in: .whitespaces)
        while let c = t.first, !c.isLetter, !c.isNumber, !"\"'@#".contains(c) { t.removeFirst(); t = t.trimmingCharacters(in: .whitespaces) }
        if t.count >= 2, t[t.index(after: t.startIndex)] == " ", let c = t.first, !c.isLetter || "$®©*".contains(c) {
            t = String(t.dropFirst(2))
        }
        // Sondaki uzun nokta dizisi ("for....") tek üç noktaya.
        while t.hasSuffix("..") && !t.hasSuffix("...") || t.hasSuffix("....") { t.removeLast() }
        guard t.filter(\.isLetter).count >= 2 else { return nil }
        // Kısa kırıntı ("1a", "m9g", "185", "eN", "meg"): yalnız "Cal", "Ara" gibi büyük harfle başlayan düz kelime kalır.
        if t.count <= 4, t.range(of: #"^[A-Z][a-z]+[!?.]?$"#, options: .regularExpression) == nil { return nil }
        // Sayaç kırıntısı: her parçası en çok 3 karakter ve en az biri rakamlı ("O1K D7", "443 5", "1K 7").
        let parca = t.split(separator: " ")
        if parca.count <= 4, parca.allSatisfy({ $0.count <= 3 }), parca.contains(where: { $0.contains(where: \.isNumber) }) { return nil }
        if t.range(of: #"^\d{1,2}:\d{2}\s*(am|pm|AM|PM)?$"#, options: .regularExpression) != nil { return nil }
        return t
    }

    /// Arayüz yazısı mı (telefon, not, mektup), dünya yazısı mı (tabela, plaka, dükkân adı, yer adı)?
    /// Selim, 2026-12-01: "ekranda bir yazı görünce yanda pencere açılıyor". Tabelalar kısa ve çoğu büyük harfli tek
    /// satırdır ("Kelly County", "LIQUOR"); telefon ve not ekranı küçük harfli, birden çok kelimelik cümle satırları taşır.
    /// Kural: küçük harf içeren, en az iki kelimelik en az 2 satır ve bu satırlarda toplam en az 6 kelime. Oyuna bakmaz.
    nonisolated static func ekranYazisiMi(_ satirlar: [(String, CGRect, CGPoint)]) -> Bool {
        let cumleler = satirlar.compactMap { temizle($0.0) }.filter { t in
            t.contains(where: \.isLowercase) && t.split(separator: " ").count >= 2
        }
        let kelime = cumleler.reduce(0) { $0 + $1.split(separator: " ").count }
        return cumleler.count >= 2 && kelime >= 6
    }

    nonisolated static func anahtar(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// Kısa, noktalamasız, büyük harfle başlayan satır: ad ya da başlık ("Brian", "Rusty Anchor", "Messages").
    nonisolated static func adMi(_ s: String) -> Bool {
        if s.hasPrefix("@") { return !s.contains(" ") }   // kullanıcı adı ("@MaleekRivers")
        guard let c = s.first, c.isUppercase else { return false }
        return s.split(separator: " ").count <= 3 && s.count <= 24 && !s.contains(where: { ".!?,…:".contains($0) })
    }

    nonisolated static func grupla(_ satirlar: [(String, CGRect, CGPoint)]) -> [EkranBlok] {
        let temiz = satirlar.compactMap { s in temizle(s.0).map { (metin: $0, kutu: s.1, sol: s.2) } }
        guard !temiz.isEmpty else { return [] }
        // Satır boyu: yatık telefonda uzun satırın kutusu şişer; kısa satırlarınki doğruya yakın, alt çeyrek alınır.
        let boylar = temiz.map { $0.kutu.height }.sorted()
        let hm = boylar[boylar.count / 4]
        // Satırlar sol üst köşelerine göre dizilir (2026-12-01, Selim'in ekranı: telefon yatıkken uzun satırın ortası
        // kısa satırınkinden aşağıda kalıyor, "this!" "Im the Don Diddler..."ın üstüne geçiyordu).
        // Bir satır ancak sol kenarı hizalı ve hemen altındaysa üstteki öbeğe eklenir: aynı balonun / paragrafın satırları
        // aynı yerden başlar; sağdaki "Good luck" ile soldaki balon, "Lmk how it goes" ile "Dropped that..." ayrılır.
        let sirali = temiz.sorted { $0.sol.y > $1.sol.y }
        var obekler: [[(metin: String, kutu: CGRect, sol: CGPoint)]] = []
        for s in sirali {
            var aday: Int?
            var enYakin = CGFloat.greatestFiniteMagnitude
            for i in obekler.indices {
                let son = obekler[i].last!
                let dy = son.sol.y - s.sol.y
                let dx = abs(son.sol.x - s.sol.x)
                if dy > 0, dy <= hm * 2.2, dx <= 0.04, dy < enYakin { aday = i; enYakin = dy }
            }
            // Gövdesi olan öbeğin altına gelen ad yeni öğedir ("@Ad / View recent posts / @Ad2 ..."); "@" her zaman yeni öğe.
            let yeniOge = s.metin.hasPrefix("@") || adMi(s.metin) && (aday.map { obekler[$0].count >= 2 || !adMi(obekler[$0][0].metin) } ?? true)
            if let i = aday, !yeniOge { obekler[i].append(s) } else { obekler.append([s]) }
        }
        obekler.sort { $0[0].sol.y > $1[0].sol.y }
        return obekler.map { o in
            let metinler = o.map(\.metin)
            var ad: String?
            var govde = metinler
            // Tek satırlık öbek ancak her kelimesi büyük harfle başlıyorsa ad/başlıktır ("Rusty Anchor", "Map Pin Expired");
            // "Good luck" gibi kısa mesaj çevrilir.
            let tekSatirAd = metinler.count > 1 || metinler[0].hasPrefix("@")
                || metinler[0].split(separator: " ").allSatisfy { $0.first?.isUppercase ?? false }
            if adMi(metinler[0]) && tekSatirAd { ad = metinler[0]; govde.removeFirst() }
            let g = govde.joined(separator: " ")
            return EkranBlok(id: anahtar((ad ?? "") + g), ad: ad, govde: g, ceviri: nil)
        }
    }
}
