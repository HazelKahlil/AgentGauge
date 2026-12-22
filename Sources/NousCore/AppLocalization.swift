import Foundation
import Combine
import os

public extension Notification.Name {
    static let nousLanguageDidChange = Notification.Name("Nous.LanguageDidChange")
}

/// Canonical 10-language roster shared 1:1 between the Nous website and macOS client.
public enum AppLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case zh = "zh"
    case en = "en"
    case ja = "ja"
    case de = "de"
    case es = "es"
    case fr = "fr"
    case pt = "pt"
    case tr = "tr"
    case ar = "ar"
    case hi = "hi"

    public var id: String { rawValue }

    public var nativeName: String {
        switch self {
        case .zh: return "简体中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .de: return "Deutsch"
        case .es: return "Español"
        case .fr: return "Français"
        case .pt: return "Português"
        case .tr: return "Türkçe"
        case .ar: return "العربية"
        case .hi: return "हिन्दी"
        }
    }

    public var bcp47Tag: String {
        switch self {
        case .zh: return "zh-Hans"
        case .en: return "en"
        case .ja: return "ja"
        case .de: return "de"
        case .es: return "es"
        case .fr: return "fr"
        case .pt: return "pt"
        case .tr: return "tr"
        case .ar: return "ar"
        case .hi: return "hi"
        }
    }

    public var isRTL: Bool { self == .ar }

    public static func normalize(_ raw: String?) -> AppLanguage? {
        guard let raw else { return nil }
        let low = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = AppLanguage(rawValue: low) { return exact }
        let prefix = low.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? low
        return AppLanguage(rawValue: prefix)
    }

    /// Splits a word into independently animated units for `TurningWordText`:
    /// keeps joined Arabic words intact as single runs, and preserves Swift extended grapheme clusters
    /// (including Hindi consonant + virama + vowel matra clusters and CJK characters).
    public static func segmentWord(_ word: String) -> [String] {
        guard !word.isEmpty else { return [] }
        var pieces: [String] = []
        var arabicBuffer = ""

        func isArabicScalar(_ scalar: Unicode.Scalar) -> Bool {
            let v = scalar.value
            return (0x0600...0x06FF).contains(v)
                || (0x0750...0x077F).contains(v)
                || (0x08A0...0x08FF).contains(v)
                || (0xFB50...0xFDFF).contains(v)
                || (0xFE70...0xFEFF).contains(v)
        }

        for ch in word {
            let hasArabic = ch.unicodeScalars.contains(where: isArabicScalar)
            if hasArabic {
                arabicBuffer.append(ch)
            } else {
                if !arabicBuffer.isEmpty {
                    pieces.append(arabicBuffer)
                    arabicBuffer.removeAll(keepingCapacity: true)
                }
                pieces.append(String(ch))
            }
        }
        if !arabicBuffer.isEmpty {
            pieces.append(arabicBuffer)
        }
        return pieces
    }
}

/// Zero-IPC in-memory language store (`AGENTS.md` Rule 3.1 compliant: never touches `UserDefaults` in render/hover loops).
public final class AppLanguageStore: ObservableObject, @unchecked Sendable {
    public static let defaultsKey = "AgentGauge.appLanguage.v1"
    public static let shared = AppLanguageStore()

    private static let fastLock: OSAllocatedUnfairLock<AppLanguage> = {
        let initial: AppLanguage
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            initial = .zh
        } else if let saved = AppLanguage.normalize(UserDefaults.standard.string(forKey: defaultsKey)) {
            initial = saved
        } else {
            initial = .zh
        }
        return OSAllocatedUnfairLock(initialState: initial)
    }()

    public nonisolated static var currentLanguage: AppLanguage {
        fastLock.withLock { $0 }
    }

    @Published public private(set) var language: AppLanguage
    @Published public private(set) var turnCount: Int = 0

    private init() {
        self.language = Self.fastLock.withLock { $0 }
    }

    @MainActor
    public func setLanguage(_ next: AppLanguage, persist: Bool = true, animatedTurn: Bool = true) {
        let changed = (language != next)
        Self.fastLock.withLock { $0 = next }
        if changed {
            language = next
        }
        if animatedTurn && changed {
            turnCount &+= 1
        }
        if persist {
            UserDefaults.standard.set(next.rawValue, forKey: Self.defaultsKey)
        }
        if changed {
            NotificationCenter.default.post(name: .nousLanguageDidChange, object: next)
        }
    }
}

/// Fast `O(1)` static dictionary localizer keyed by canonical Simplified Chinese UI strings.
/// Returns `zh` in `O(1)` zero-lookup time when `.zh` is active, preserving 100% compatibility with existing unit tests.
public enum L10n {
    public static func tr(_ zh: String, lang: AppLanguage? = nil) -> String {
        let active = lang ?? AppLanguageStore.currentLanguage
        if active == .zh || zh.isEmpty { return zh }
        if let row = table[zh] {
            return row[active] ?? row[.en] ?? zh
        }
        return zh
    }

    /// Tuple pack helper: `[en, ja, de, es, fr, pt, tr, ar, hi]`
    private static func pack(
        _ en: String, _ ja: String, _ de: String, _ es: String, _ fr: String,
        _ pt: String, _ tr: String, _ ar: String, _ hi: String
    ) -> [AppLanguage: String] {
        [
            .en: en, .ja: ja, .de: de, .es: es, .fr: fr,
            .pt: pt, .tr: tr, .ar: ar, .hi: hi
        ]
    }

    private static let table: [String: [AppLanguage: String]] = [
        // MARK: Navigation & Country Menu
        "概览": pack("Overview", "概要", "Übersicht", "Resumen", "Aperçu", "Visão Geral", "Genel Bakış", "نظرة عامة", "ओवरव्यू"),
        "通用": pack("General", "一般", "Allgemein", "General", "Général", "Geral", "Genel", "عام", "सामान्य"),
        "外观": pack("Appearance", "外観", "Darstellung", "Apariencia", "Apparence", "Aparência", "Görünüm", "المظهر", "दिखावट"),
        "监控预警": pack("Alerts", "アラート", "Warnungen", "Alertas", "Alertes", "Alertas", "Uyarılar", "التنبيهات", "अलर्ट"),
        "Token 花费": pack("Token Spend", "Token 消費", "Token-Kosten", "Gasto Token", "Coût Token", "Gasto Token", "Token Maliyeti", "إنفاق التوكن", "टोकन खर्च"),
        "顶部导航": pack("Top Navigation", "上部ナビゲーション", "Obere Navigation", "Navegación superior", "Navigation supérieure", "Navegação superior", "Üst Gezinme", "التنقل العلوي", "शीर्ष नेविगेशन"),
        "返回概览": pack("Back to Overview", "概要に戻る", "Zur Übersicht", "Volver a Resumen", "Retour à l’aperçu", "Voltar à Visão Geral", "Genel Bakış’a Dön", "العودة إلى نظرة عامة", "ओवरव्यू पर लौटें"),
        "全局": pack("Global", "全体", "Global", "Global", "Global", "Global", "Genel", "عام", "ग्लोबल"),
        "监控应用": pack("Monitored Apps", "監視アプリ", "Überwachte Apps", "Apps monitoreadas", "Apps suivies", "Apps monitorados", "İzlenen Uygulamalar", "التطبيقات المراقبة", "निगरानी ऐप्स"),
        "管理监控应用": pack("Manage Monitored Apps", "監視アプリを管理", "Überwachte Apps verwalten", "Gestionar apps", "Gérer les apps", "Gerenciar apps", "Uygulamaları Yönet", "إدارة التطبيقات", "ऐप्स प्रबंधित करें"),
        "添加或移除监控应用": pack("Add or remove monitored apps", "監視アプリを追加・削除", "Apps hinzufügen oder entfernen", "Añadir o quitar apps", "Ajouter ou retirer des apps", "Adicionar ou remover apps", "Uygulama ekle veya kaldır", "إضافة أو إزالة التطبيقات", "ऐप्स जोड़ें या हटाएँ"),
        "管理应用": pack("Manage Apps", "アプリ管理", "Apps verwalten", "Gestionar apps", "Gérer les apps", "Gerenciar apps", "Uygulamalar", "إدارة التطبيقات", "ऐप्स प्रबंधित करें"),
        "添加应用": pack("Add Apps", "アプリを追加", "Apps hinzufügen", "Añadir apps", "Ajouter des apps", "Adicionar apps", "Uygulama Ekle", "إضافة تطبيق", "ऐप जोड़ें"),
        "尚未选择监控应用": pack("No monitored apps selected", "監視アプリが未選択です", "Keine Apps ausgewählt", "Sin apps seleccionadas", "Aucune app sélectionnée", "Nenhum app selecionado", "Uygulama seçilmedi", "لم يتم اختيار تطبيقات", "कोई ऐप चयनित नहीं"),
        "监控已暂停": pack("Monitoring paused", "監視一時停止中", "Überwachung pausiert", "Monitoreo en pausa", "Surveillance en pause", "Monitoramento pausado", "İzleme duraklatıldı", "المراقبة متوقفة", "निगरानी रुकी है"),
        "常用设置": pack("Quick Settings", "よく使う設定", "Schnelleinstellungen", "Ajustes rápidos", "Réglages rapides", "Ajustes rápidos", "Hızlı Ayarlar", "إعدادات سريعة", "त्वरित सेटिंग्स"),
        "Dock 图标余量": pack("Dock Icon Gauge", "Dock アイコン残量", "Dock-Icon-Anzeige", "Medidor en el Dock", "Jauge d’icône Dock", "Medidor no Dock", "Dock İkon Göstergesi", "مقياس أيقونة Dock", "Dock आइकन गेज"),
        "菜单栏图标": pack("Menu Bar Icon", "メニューバーアイコン", "Menüleisten-Icon", "Icono de barra de menús", "Icône de barre des menus", "Ícone da Barra de Menus", "Menü Çubuğu İkonu", "أيقونة شريط القوائم", "मेन्यू बार आइकन"),
        "更新日志": pack("Changelog", "更新履歴", "Changelog", "Cambios", "Notes", "Novidades", "Sürümler", "السجل", "चेंजलॉग"),
        "主题": pack("Theme", "テーマ", "Thema", "Tema", "Thème", "Tema", "Tema", "المظهر", "थीम"),
        "币种": pack("Currency", "通貨", "Währung", "Moneda", "Devise", "Moeda", "Para Birimi", "العملة", "मुद्रा"),
        "语言": pack("Language", "言語", "Sprache", "Idioma", "Langue", "Idioma", "Dil", "اللغة", "भाषा"),
        "界面显示语言": pack(
            "Interface display language",
            "インターフェース表示言語",
            "Anzeigesprache der Oberfläche",
            "Idioma de la interfaz",
            "Langue d’affichage de l’interface",
            "Idioma da interface",
            "Arayüz görüntüleme dili",
            "لغة عرض الواجهة",
            "इंटरफ़ेस प्रदर्शन भाषा"
        ),
        "界面显示语言与切换动效": pack(
            "Interface display language & animated country reel",
            "インターフェース表示言語と国別ジオラマ演出",
            "Anzeigesprache & animiertes Länder-Menü",
            "Idioma de la interfaz y menú animado",
            "Langue d’affichage et menu animé",
            "Idioma da interface e menu animado",
            "Arayüz dili ve animasyonlu ülke menüsü",
            "لغة الواجهة وقائمة البلدان المتحركة",
            "इंटरफ़ेस भाषा और एनिमेटेड मेन्यू"
        ),
        "浅色": pack("Light", "ライト", "Hell", "Claro", "Clair", "Claro", "Açık", "فاتح", "लाइट"),
        "深色": pack("Dark", "ダーク", "Dunkel", "Oscuro", "Sombre", "Escuro", "Koyu", "داكن", "डार्क"),

        // MARK: General & Updates
        "界面与运行": pack("Interface & Runtime", "表示と動作", "Oberfläche & Betrieb", "Interfaz y ejecución", "Interface & exécution", "Interface e execução", "Arayüz ve Çalışma", "الواجهة والتشغيل", "इंटरफ़ेस व संचालन"),
        "设置导航": pack("Navigation", "ナビゲーション", "Navigation", "Navegación", "Navigation", "Navegação", "Gezinme", "التنقل", "नेविगेशन"),
        "顶部": pack("Top Bar", "上部バー", "Oben", "Arriba", "Haut", "Topo", "Üst", "علوي", "शीर्ष"),
        "侧边栏": pack("Sidebar", "サイドバー", "Seitenleiste", "Lateral", "Latérale", "Lateral", "Kenar", "جانبي", "साइडबार"),
        "监控状态": pack("Monitoring Status", "監視ステータス", "Überwachungsstatus", "Estado del monitoreo", "État du suivi", "Status do monitoramento", "İzleme Durumu", "حالة المراقبة", "निगरानी स्थिति"),
        "需要辅助功能权限以感应 Dock 悬停": pack(
            "Requires Accessibility permission to detect Dock hover",
            "Dock のホバー検知にアクセシビリティ権限が必要です",
            "Bedienungshilfen erforderlich für Dock-Hover",
            "Requiere permiso de Accesibilidad para detectar el Dock",
            "Autorisation Accessibilité requise pour le survol du Dock",
            "Requer permissão de Acessibilidade para detectar o Dock",
            "Dock algılaması için Erişilebilirlik izni gerekir",
            "يتطلب إذن تسهيلات الاستخدام لرصد تمرير Dock",
            "Dock होवर पहचानने के लिए एक्सेसिबिलिटी अनुमति आवश्यक है"
        ),
        "悬停 Dock 图标实时展示液态水位": pack(
            "Hover any Dock icon to display live liquid quota",
            "Dock アイコンにホバーしてリアルタイム水位を表示",
            "Dock-Icon überfahren für Live-Flüssigkeitspegel",
            "Pasa el cursor por el Dock para ver el nivel en vivo",
            "Survolez le Dock pour afficher le niveau liquide en direct",
            "Passe o cursor no Dock para exibir o nível líquido ao vivo",
            "Canlı sıvı seviyesi için Dock ikonunun üzerine gelin",
            "مرّر فوق أيقونة Dock لعرض المنسوب الحي",
            "लाइव लिक्विड स्तर देखने के लिए Dock आइकन पर होवर करें"
        ),
        "已暂停所有 Dock 图标液态覆盖": pack(
            "All Dock liquid overlays are currently paused",
            "すべての Dock 液体オーバーレイを一時停止中",
            "Alle Dock-Flüssigkeitsanzeigen sind pausiert",
            "Todas las capas líquidas del Dock están en pausa",
            "Toutes les jauges liquides du Dock sont en pause",
            "Todas as camadas líquidas do Dock estão pausadas",
            "Tüm Dock sıvı katmanları duraklatıldı",
            "تم إيقاف جميع طبقات السائل في Dock مؤقتاً",
            "सभी Dock लिक्विड ओवरले अभी रुके हुए हैं"
        ),
        "去授权": pack("Grant Access", "権限を許可", "Erlauben", "Autorizar", "Autoriser", "Autorizar", "İzin Ver", "منح الإذن", "अनुमति दें"),
        "运行中": pack("Running", "稼働中", "Läuft", "Activo", "Actif", "Ativo", "Çalışıyor", "نشط", "सक्रिय"),
        "已暂停": pack("Paused", "一時停止", "Pausiert", "Pausado", "En pause", "Pausado", "Duraklatıldı", "متوقف", "रुका हुआ"),
        "暂停": pack("Paused", "停止", "Pause", "Pausa", "Pause", "Pausa", "Durdu", "متوقف", "रुका"),
        "开机自启": pack("Launch at Login", "ログイン時に開く", "Beim Anmelden starten", "Abrir al iniciar sesión", "Ouvrir à la connexion", "Abrir no login", "Girişte Başlat", "التشغيل عند الدخول", "लॉगिन पर शुरू करें"),
        "登录后在菜单栏启动 Nous": pack(
            "Start Nous in the menu bar when you log in",
            "ログイン時にメニューバーで Nous を起動",
            "Nous nach der Anmeldung in der Menüleiste starten",
            "Iniciar Nous en la barra de menús al entrar",
            "Lancer Nous dans la barre des menus à l’ouverture de session",
            "Iniciar o Nous na barra de menus ao entrar",
            "Oturum açıldığında Nous’u menü çubuğunda başlat",
            "تشغيل Nous في شريط القوائم عند تسجيل الدخول",
            "लॉगिन करने पर मेन्यू बार में Nous शुरू करें"
        ),
        "自动检查更新": pack("Check for Updates Automatically", "アップデートを自動確認", "Automatisch nach Updates suchen", "Buscar actualizaciones automáticamente", "Rechercher les mises à jour automatiquement", "Buscar atualizações automaticamente", "Güncellemeleri Otomatik Denetle", "التحقق تلقائياً من التحديثات", "स्वचालित रूप से अपडेट जाँचें"),
        "检查更新": pack("Check for Updates", "アップデートを確認", "Nach Updates suchen", "Buscar actualizaciones", "Rechercher des mises à jour", "Buscar atualizações", "Güncellemeleri Denetle", "التحقق من التحديثات", "अपडेट जाँचें"),
        "查看更新": pack("View Update", "アップデートを表示", "Update ansehen", "Ver actualización", "Voir la mise à jour", "Ver atualização", "Güncellemeyi Gör", "عرض التحديث", "अपडेट देखें"),
        "正在检查…": pack("Checking…", "確認中…", "Prüfe…", "Comprobando…", "Vérification…", "Verificando…", "Denetleniyor…", "جارٍ التحقق…", "जाँच जारी…"),
        "已是最新版本": pack("Up to date", "最新バージョンです", "Auf dem neuesten Stand", "Está actualizado", "À jour", "Atualizado", "Güncel", "أحدث إصدار", "नवीनतम संस्करण"),
        "可更新": pack("Available", "更新可能", "Verfügbar", "Disponible", "Disponible", "Disponível", "Güncelle", "متاح", "उपलब्ध"),
        "检查失败，点按重试": pack("Check failed, click to retry", "確認失敗、クリックで再試行", "Fehlgeschlagen, erneut versuchen", "Error, pulsa para reintentar", "Échec, cliquer pour réessayer", "Falhou, clique para tentar", "Başarısız, tekrar deneyin", "فشل التحقق، انقر للإعادة", "विफल, पुनः प्रयास करें"),
        "更新失败，查看详情": pack("Update failed, view details", "更新失敗、詳細を表示", "Update fehlgeschlagen, Details", "Error al actualizar, ver detalles", "Échec de mise à jour, détails", "Falha ao atualizar, detalhes", "Güncelleme hatası, ayrıntılar", "فشل التحديث، التفاصيل", "अपडेट विफल, विवरण देखें"),
        "正在安装，稍后重启…": pack("Installing, restarting shortly…", "インストール中、まもなく再起動…", "Installiere, Neustart folgt…", "Instalando, reiniciando…", "Installation, redémarrage…", "Instalando, reiniciando…", "Kuruluyor, yeniden başlatılacak…", "جارٍ التثبيت وإعادة التشغيل…", "इंस्टॉल हो रहा है, रीस्टार्ट…"),
        "更新说明": pack("Release Notes", "リリースノート", "Versionshinweise", "Notas de la versión", "Notes de version", "Notas da versão", "Sürüm Notları", "ملاحظات الإصدار", "रिलीज़ नोट्स"),
        "查看全部版本 ↗": pack("View all releases ↗", "すべての履歴を見る ↗", "Alle Versionen ansehen ↗", "Ver todas las versiones ↗", "Voir toutes les versions ↗", "Ver todas as versões ↗", "Tüm sürümleri gör ↗", "عرض كل الإصدارات ↗", "सभी संस्करण देखें ↗"),
        "运行日志": pack("Logs", "動作ログ", "Protokolle", "Registros", "Journaux", "Logs", "Günlükler", "السجلات", "लॉग"),
        "暂无运行日志": pack("No runtime logs yet", "実行ログはまだありません", "Noch keine Protokolle", "Aún no hay registros", "Aucun journal disponible", "Nenhum log ainda", "Henüz günlük yok", "لا توجد سجلات بعد", "अभी कोई लॉग नहीं"),
        "完成": pack("Done", "完了", "Fertig", "Listo", "Terminé", "Concluído", "Tamam", "تم", "पूर्ण"),
        "清空": pack("Clear", "消去", "Leeren", "Limpiar", "Effacer", "Limpar", "Temizle", "مسح", "साफ़ करें"),
        "复制": pack("Copy", "コピー", "Kopieren", "Copiar", "Copier", "Copiar", "Kopyala", "نسخ", "कॉपी"),
        "关闭": pack("Close", "閉じる", "Schließen", "Cerrar", "Fermer", "Fechar", "Kapat", "إغلاق", "बंद करें"),
        "重试": pack("Retry", "再試行", "Wiederholen", "Reintentar", "Réessayer", "Tentar novamente", "Tekrar Dene", "إعادة", "पुनः प्रयास"),
        "详情": pack("Details", "詳細", "Details", "Detalles", "Détails", "Detalhes", "Ayrıntılar", "التفاصيل", "विवरण"),
        "一键更新": pack("Update Now", "今すぐ更新", "Jetzt aktualisieren", "Actualizar ahora", "Mettre à jour", "Atualizar agora", "Şimdi Güncelle", "تحديث الآن", "अभी अपडेट करें"),
        "安装中": pack("Installing", "導入中", "Installiere", "Instalando", "Installation", "Instalando", "Kuruluyor", "يُثبّت", "इंस्टॉल जारी"),

        // MARK: Appearance, Dock Styles & Tones
        "恢复默认": pack("Reset Defaults", "デフォルトに戻す", "Zurücksetzen", "Restablecer", "Réinitialiser", "Restaurar padrão", "Varsayılana Dön", "استعادة الافتراضي", "डिफ़ॉल्ट रीसेट"),
        "Dock 图标": pack("Dock Icon", "Dock アイコン", "Dock-Icon", "Icono Dock", "Icône Dock", "Ícone Dock", "Dock İkonu", "أيقونة Dock", "Dock आइकन"),
        "菜单栏": pack("Menu Bar", "メニューバー", "Menüleiste", "Barra menús", "Barre menus", "Barra Menus", "Menü Çubuğu", "شريط القوائم", "मेन्यू बार"),
        "图标余量样式": pack("Dock Gauge Styles", "アイコン残量スタイル", "Dock-Anzeigestile", "Estilos del medidor Dock", "Styles de jauge Dock", "Estilos do medidor Dock", "Dock Gösterge Stilleri", "أنماط مقياس Dock", "Dock गेज स्टाइल"),
        "显示与微调": pack("Display & Fine-Tuning", "表示と微調整", "Anzeige & Feineinstellung", "Visualización y ajuste", "Affichage & réglages fins", "Exibição e ajuste fino", "Görünüm ve İnce Ayar", "العرض والضبط الدقيق", "प्रदर्शन व सूक्ष्म सेटिंग"),
        "样式微调": pack("Fine-Tune Badge", "バッジ微調整", "Badge anpassen", "Ajustar insignia", "Ajuster le badge", "Ajustar selo", "Rozet İnce Ayarı", "ضبط الشارة", "बैज समायोजन"),
        "悬停详情": pack("Hover Card", "ホバー詳細", "Hover-Karte", "Tarjeta flotante", "Carte au survol", "Cartão ao passar", "Üzerine Gelme Kartı", "بطاقة التمرير", "होवर कार्ड"),
        "多模型": pack("All Models", "全モデル", "Alle Modelle", "Multimodelo", "Multi-modèle", "Multimodelo", "Çoklu Model", "كل النماذج", "सभी मॉडल"),
        "仅主额度": pack("Primary Only", "主枠のみ", "Nur Hauptwert", "Solo principal", "Principal seul", "Só principal", "Yalnız Ana", "الرئيسية فقط", "केवल मुख्य"),
        "显示图标余量": pack("Show Dock Gauge Number", "アイコン残量を表示", "Dock-Zahl anzeigen", "Mostrar cifra en el Dock", "Afficher le chiffre sur le Dock", "Mostrar número no Dock", "Dock Rakamını Göster", "إظهار رقم الحصة على Dock", "Dock पर संख्या दिखाएँ"),
        "显示百分号": pack("Show Percentage Sign (%)", "パーセント記号を表示", "Prozentzeichen anzeigen", "Mostrar símbolo %", "Afficher le symbole %", "Mostrar símbolo %", "Yüzde İşaretini Göster", "إظهار علامة النسبة %", "प्रतिशत चिह्न दिखाएँ"),
        "Dock 水色": pack("Dock Water Tint", "Dock 水色", "Dock-Wasserfarbe", "Tono del agua en Dock", "Teinte d’eau du Dock", "Cor da água no Dock", "Dock Su Rengi", "لون ماء Dock", "Dock जल रंग"),
        "账户与数据": pack("Account & Data", "アカウントとデータ", "Konto & Daten", "Cuenta y datos", "Compte & données", "Conta e dados", "Hesap ve Veri", "الحساب والبيانات", "खाता व डेटा"),
        "本地 Token 花费明细": pack("Local Token Spend Breakdown", "ローカル Token 消費明細", "Lokale Token-Kostenaufschlüsselung", "Detalle local de gasto de tokens", "Détail local des dépenses Token", "Detalhe local de gasto de tokens", "Yerel Token Harcama Detayı", "تفاصيل إنفاق التوكن المحلي", "लोकल टोकन खर्च विवरण"),

        // 16 Dock Badge Styles (shortTitle)
        "实底大读数": pack("Solid readout", "ソリッド表示", "Vollanzeige", "Lectura sólida", "Lecture pleine", "Leitura sólida", "Dolgu okuma", "قراءة مصمتة", "ठोस पठन"),
        "底栏细条读数": pack("Bottom progress", "下部プログレス", "Unten-Leiste", "Barra inferior", "Barre basse", "Barra inferior", "Alt çubuk", "شريط سفلي", "निचली पट्टी"),
        "窄竖侧尺读数": pack("Side scale", "サイドスケール", "Seitenskala", "Escala lateral", "Échelle latérale", "Escala lateral", "Yan ölçek", "مقياس جانبي", "साइड स्केल"),
        "圆环紧凑短签": pack("Ring readout", "リング表示", "Ring-Anzeige", "Anillo compacto", "Anneau compact", "Anel compacto", "Halka rozet", "حلقة مدمجة", "रिंग बैज"),
        "余量重置双行": pack("Quota & reset", "残量 & リセット", "Quote & Reset", "Cuota y reinicio", "Quota & reset", "Cota e reset", "Kota ve sıfırlama", "الحصة والتصفير", "कोटा व रीसेट"),
        "截图顶栏时间": pack("Top timer scrim", "上部タイマー", "Top-Timer", "Temporizador sup.", "Minuteur haut", "Timer superior", "Üst sayaç", "مؤقت علوي", "टॉप टाइमर"),
        "动态反相字": pack("Dynamic split", "ダイナミック反転", "Dynamik-Split", "Corte dinámico", "Coupe dynamique", "Corte dinâmico", "Dinamik bölme", "انقسام ديناميكي", "डायनामिक स्प्लिट"),
        "微晶描边字": pack("Micro-halo text", "マイクロハロー", "Mikro-Halo", "Texto micro-halo", "Micro-halo", "Micro-halo", "Mikro hale", "هالة دقيقة", "माइक्रो-हेलो"),
        "同心R角(避让)": pack("Concentric pill", "同心ピル", "R-Kapsel", "Píldora R", "Pilule R", "Pílula R", "R-kapsül", "كبسولة R", "R-कैप्सूल"),
        "光圈扇叶扫描": pack("Aperture sweep", "アパーチャスイープ", "Blenden-Sweep", "Barrido diafragma", "Diaphragme", "Varredura íris", "Diyafram tarama", "مسح العدسة", "एपर्चर स्वीप"),
        "像素LED点阵": pack("Pixel LED matrix", "ピクセル LED", "Pixel-LED", "Matriz LED", "Matrice LED", "Matriz LED", "Piksel LED", "مصفوفة LED", "पिक्सेल LED"),
        "双轨微仪表": pack("Dual-track HUD", "デュアル HUD", "Dual-HUD", "HUD doble pista", "Double HUD", "HUD duplo", "Çift izli HUD", "عداد مزدوج", "ड्यूल HUD"),
        "博朗圆弧指针": pack("Braun arc needle", "Braun アーク針", "Braun-Zeiger", "Aguja Braun", "Aiguille Braun", "Ponteiro Braun", "Braun ibresi", "مؤشر Braun", "Braun सुई"),
        "底部5格晶块": pack("5-cell prism bar", "5 セルプリズム", "5-Zellen-Prisma", "Prisma 5 celdas", "Prisme 5 blocs", "Prisma 5 células", "5 hücre prizma", "منشور 5 خلايا", "5-सेल प्रिज़्म"),
        "顶部灵动微岛": pack("Dynamic micro-island", "マイクロアイランド", "Mikro-Insel", "Micro-isla", "Micro-îlot", "Micro-ilha", "Mikro ada", "جزيرة مصغّرة", "माइक्रो-आइलैंड"),
        "顶部弧形光眉": pack("Top energy brow", "トップエナジー", "Top-Lichtbogen", "Arco superior", "Arche haute", "Arco superior", "Üst ışık yayı", "قوس علوي", "टॉप आर्क"),

        // NumberColorMode & Mineral Colors
        "智能反转": pack("Smart Invert", "スマート反転", "Smart-Invert", "Inversión inteligente", "Inversion auto", "Inversão inteligente", "Akıllı Tersleme", "عكس ذكي", "स्मार्ट इनवर्ट"),
        "高级烟灰": pack("Smoke Gray", "スモークグレー", "Rauchgrau", "Gris humo", "Gris fumée", "Cinza fumaça", "Duman Grisi", "رمادي دخاني", "स्मोक ग्रे"),
        "深黑曜石": pack("Obsidian Ink", "オブシディアン", "Obsidian", "Obsidiana", "Obsidienne", "Obsidiana", "Obsidyen", "أسود سبجي", "ओब्सिडियन"),
        "主题水色": pack("Adaptive Tint", "テーマ水色", "Wasser-Akzent", "Tono del agua", "Teinte d’eau", "Tono da água", "Su Rengi", "لون الماء", "जल टोन"),
        "纯白": pack("Pure White", "ピュアホワイト", "Reinweiß", "Blanco puro", "Blanc pur", "Branco puro", "Saf Beyaz", "أبيض نقي", "शुद्ध सफ़ेद"),

        // MARK: Monitoring & Alerts
        "消耗速率预测、阈值提醒与本机脚本接口": pack(
            "Burn-rate projections, threshold alerts & local CLI JSON output",
            "消費ペース予測、しきい値通知、ローカル CLI 出力",
            "Verbrauchsprognose, Schwellenwarnungen & lokale JSON-CLI",
            "Previsión de consumo, alertas de umbral y CLI JSON local",
            "Prévision d’usure, alertes de seuil et sortie JSON locale",
            "Previsão de consumo, alertas de limite e CLI JSON local",
            "Tükenme tahmini, eşik uyarıları ve yerel JSON CLI",
            "توقعات الاستهلاك، تنبيهات الحدود ومخرجات JSON المحلية",
            "खपत अनुमान, सीमा अलर्ट और लोकल JSON CLI"
        ),
        "消耗速率预测": pack("Burn-Rate Forecast", "消費ペース予測", "Verbrauchsprognose", "Previsión de agotamiento", "Prévision d’épuisement", "Previsão de esgotamento", "Tükenme Hızı Tahmini", "توقع معدل الاستهلاك", "खपत दर अनुमान"),
        "预计在当前周期重置前提前耗尽时提示": pack(
            "Warn when current pace will exhaust quota before reset",
            "リセット前に使い切るペースのとき通知します",
            "Warnen, wenn das Kontingent vor dem Reset erschöpft wird",
            "Avisar si el ritmo actual agotará la cuota antes del reinicio",
            "Avertir si le rythme actuel épuise le quota avant la réinitialisation",
            "Avisar quando o ritmo atual esgotar a cota antes do reset",
            "Mevcut hız sıfırlamadan önce kotayı bitirecekse uyar",
            "التنبيه عند توقع نفاد الحصة قبل موعد التصفير",
            "रीसेट से पहले कोटा समाप्त होने की गति पर चेतावनी दें"
        ),
        "本地通知": pack("Local Notifications", "ローカル通知", "Lokale Mitteilungen", "Notificaciones locales", "Notifications locales", "Notificações locais", "Yerel Bildirimler", "إشعارات محلية", "लोकल सूचनाएँ"),
        "同一个重置周期内同一条件仅提醒一次": pack(
            "Fires at most once per condition within the same reset window",
            "同じリセット周期内では条件ごとに 1 回だけ通知",
            "Pro Reset-Zyklus und Bedingung maximal eine Warnung",
            "Se envía como máximo una vez por condición en cada ciclo",
            "Une seule alerte par condition au cours d’un même cycle",
            "Notifica no máximo uma vez por condição em cada ciclo",
            "Aynı sıfırlama döngüsünde koşul başına yalnızca bir kez bildirir",
            "تنبيه واحد كحد أقصى لكل شرط خلال نفس دورة التصفير",
            "एक ही रीसेट चक्र में प्रति स्थिति केवल एक बार सूचना"
        ),
        "通知条件": pack("Alert Triggers", "通知条件", "Auslöser", "Condiciones de alerta", "Conditions d’alerte", "Condições de alerta", "Bildirim Koşulları", "شروط التنبيه", "सूचना शर्तें"),
        "开启本地通知后生效": pack("Enable Local Notifications first", "ローカル通知をオンにすると有効", "Nach Aktivierung lokaler Mitteilungen aktiv", "Activa las notificaciones locales primero", "Activez d’abord les notifications locales", "Ative as notificações locais primeiro", "Yerel bildirimler açıldığında etkinleşir", "تُفعّل بعد تشغيل الإشعارات المحلية", "लोकल सूचनाएँ चालू करने पर सक्रिय"),
        "低余量阈值": pack("Low Quota Threshold", "残り枠しきい値", "Warnschwelle", "Umbral de cuota baja", "Seuil de quota bas", "Limite de cota baixa", "Düşük Kota Eşiği", "حد الحصة المنخفضة", "कम कोटा सीमा"),
        "低于阈值": pack("Below Threshold", "しきい値未満", "Unter Schwellenwert", "Por debajo del umbral", "Sous le seuil", "Abaixo do limite", "Eşiğin Altında", "أقل من الحد", "सीमा से कम"),
        "额度耗尽": pack("Quota Exhausted", "枠の枯渇", "Kontingent erschöpft", "Cuota agotada", "Quota épuisé", "Cota esgotada", "Kota Tükendi", "نفاد الحصة", "कोटा समाप्त"),
        "额度重置恢复": pack("Quota Restored on Reset", "枠のリセット回復", "Kontingent zurückgesetzt", "Cuota restaurada", "Quota réinitialisé", "Cota restaurada", "Kota Sıfırlandı", "استعادة الحصة", "कोटा बहाल"),
        "连续 3 次刷新失败": pack("3 Consecutive Refresh Failures", "3 回連続の更新失敗", "3 fehlgeschlagene Abfragen", "3 fallos seguidos de actualización", "3 échecs d’actualisation consécutifs", "3 falhas seguidas de atualização", "Arka Arkaya 3 Yenileme Hatası", "فشل التحديث 3 مرات متتالية", "लगातार 3 रीफ़्रेश विफलताएँ"),
        "官方服务异常": pack("Official Service Outage", "公式サービスの障害", "Offizielle Dienststörung", "Incidencia del servicio oficial", "Incident du service officiel", "Instabilidade no serviço oficial", "Resmi Servis Kesintisi", "عطل في الخدمة الرسمية", "आधिकारिक सेवा बाधा"),
        "发送测试通知": pack("Send Test Notification", "テスト通知を送信", "Testmitteilung senden", "Enviar notificación de prueba", "Envoyer une notification test", "Enviar notificação de teste", "Test Bildirimi Gönder", "إرسال إشعار تجريبي", "टेस्ट सूचना भेजें"),
        "检查官方服务状态": pack("Check Official Status Feeds", "公式サービス状況を確認", "Offiziellen Dienststatus prüfen", "Comprobar estado oficial", "Vérifier l’état des services", "Verificar status oficial", "Resmi Servis Durumunu Denetle", "فحص حالة الخدمات الرسمية", "आधिकारिक सेवा स्थिति जाँचें"),
        "检查中…": pack("Checking…", "確認中…", "Prüfe…", "Comprobando…", "Vérification…", "Verificando…", "Denetleniyor…", "جارٍ الفحص…", "जाँच जारी…"),
        "脚本 / 状态栏 `--json` 接口": pack("Script / Status Bar `--json` CLI", "スクリプト / `--json` CLI 出力", "Skript / Statusleisten `--json` CLI", "CLI `--json` para scripts", "Interface CLI `--json`", "CLI `--json` para scripts", "Betik / Durum Çubuğu `--json` CLI", "واجهة `--json` للنصوص البرمجية", "स्क्रिप्ट / स्टेटस बार `--json` CLI"),
        "复制命令": pack("Copy Command", "コマンドをコピー", "Befehl kopieren", "Copiar comando", "Copier la commande", "Copiar comando", "Komutu Kopyala", "نسخ الأمر", "कमांड कॉपी करें"),
        "已复制命令": pack("Copied", "コピーしました", "Kopiert", "Copiado", "Copié", "Copiado", "Kopyalandı", "تم النسخ", "कॉपी हो गया"),
        "直接读取本机脱敏缓存，零网络耗时，适用于 Raycast / SketchyBar / tmux。": pack(
            "Reads redacted local cache with zero network latency — ready for Raycast, SketchyBar & tmux.",
            "通信ゼロでローカルキャッシュを即出力。Raycast / SketchyBar / tmux に最適。",
            "Liest den lokalen Cache ohne Netzwerklatenz — ideal für Raycast, SketchyBar & tmux.",
            "Lee la caché local sin red en milisegundos — ideal para Raycast, SketchyBar y tmux.",
            "Lit le cache local hors ligne en quelques ms — idéal pour Raycast, SketchyBar et tmux.",
            "Lê o cache local sem rede em milissegundos — pronto para Raycast, SketchyBar e tmux.",
            "Ağ gecikmesi olmadan yerel önbelleği okur — Raycast, SketchyBar ve tmux için hazır.",
            "يقرأ الذاكرة المحلية دون شبكة — مثالي لـ Raycast وSketchyBar وtmux.",
            "बिना नेटवर्क देरी के लोकल कैश पढ़ता है — Raycast, SketchyBar व tmux के लिए उपयुक्त।"
        ),

        // MARK: Menu Bar Popover, Context Menu & App Main Menu
        "额度": pack("Quota", "残り枠", "Quote", "Cuota", "Quota", "Cota", "Kota", "الحصة", "कोटा"),
        "花费": pack("Spend", "消費", "Kosten", "Gasto", "Coût", "Gasto", "Maliyet", "الإنفاق", "खर्च"),
        "刷新": pack("Refresh", "更新", "Neu laden", "Actualizar", "Actualiser", "Atualizar", "Yenile", "تحديث", "रीफ़्रेश"),
        "正在刷新": pack("Refreshing", "更新中", "Aktualisiere", "Actualizando", "Actualisation", "Atualizando", "Yenileniyor", "جارٍ التحديث", "रीफ़्रेश जारी"),
        "设置": pack("Settings", "設定", "Optionen", "Ajustes", "Réglages", "Ajustes", "Ayarlar", "إعدادات", "सेटिंग्स"),
        "全局监控已暂停": pack("Monitoring is paused", "監視は一時停止中です", "Überwachung ist pausiert", "Monitoreo en pausa", "Surveillance en pause", "Monitoramento pausado", "İzleme duraklatıldı", "المراقبة متوقفة مؤقتاً", "निगरानी रुकी हुई है"),
        "恢复监控": pack("Resume Monitoring", "監視を再開", "Fortsetzen", "Reanudar monitoreo", "Reprendre", "Retomar monitoramento", "İzlemeyi Sürdür", "استئناف المراقبة", "निगरानी फिर शुरू करें"),
        "登录账号": pack("Account", "ログインアカウント", "Konto", "Cuenta", "Compte", "Conta", "Hesap", "الحساب", "खाता"),
        "自动": pack("Auto", "自動", "Auto", "Auto", "Auto", "Auto", "Oto", "تلقائي", "ऑटो"),
        "自动识别": pack("Auto-detect", "自動認識", "Automatisch", "Automático", "Automatique", "Automático", "Otomatik Algıla", "تعرّف تلقائي", "स्वतः पहचान"),
        "跟随模型": pack("Active Model", "使用モデル追従", "Aktives Modell", "Modelo activo", "Modèle actif", "Modelo ativo", "Aktif Model", "النموذج النشط", "सक्रिय मॉडल"),
        "双池最低": pack("Lowest Pool", "最小プール", "Minimum", "Mínimo", "Minimum", "Mínimo", "En Düşük", "الأدنى", "न्यूनतम पूल"),
        "快捷图标": pack("Quick Icons", "クイックアイコン", "Schnellwahl", "Iconos rápidos", "Icônes rapides", "Ícones rápidos", "Hızlı İkonlar", "أيقونات سريعة", "त्वरित आइकन"),
        "全部 60 款图标": pack("All 60 Icons", "全 60 アイコン", "Alle 60 Icons", "Los 60 iconos", "Les 60 icônes", "Todos os 60 ícones", "Tüm 60 İkon", "كل الـ 60 أيقونة", "सभी 60 आइकन"),
        "导入自定义图标…": pack("Import Custom Icon…", "カスタムアイコンを読み込む…", "Eigenes Icon importieren…", "Importar icono propio…", "Importer une icône…", "Importar Ícone Próprio…", "Özel İkon İçe Aktar…", "استيراد أيقونة مخصصة…", "कस्टम आइकन आयात करें…"),
        "刷新全部额度": pack("Refresh All Quotas", "すべての残り枠を更新", "Alle Kontingente aktualisieren", "Actualizar todas las cuotas", "Actualiser tous les quotas", "Atualizar Todas as Cotas", "Tüm Kotaları Yenile", "تحديث جميع الحصص", "सभी कोटा रीफ़्रेश करें"),
        "更新": pack("Update", "更新", "Update", "Actualizar", "MàJ", "Atualizar", "Güncelle", "تحديث", "अपडेट"),
        "待授权": pack("Authorize", "未許可", "Erlauben", "Autorizar", "Autoriser", "Autorizar", "İzin Ver", "تفويض", "अनुमति"),
        "单击实时预览 · 双击或点外部完成": pack(
            "Click to preview live · Double-click or click outside when done",
            "クリックで即プレビュー · ダブルクリックまたは外側クリックで完了",
            "Klick für Live-Vorschau · Doppelklick oder außerhalb klicken zum Schließen",
            "Clic para vista previa · Doble clic o clic fuera para cerrar",
            "Clic pour aperçu direct · Double-clic ou clic extérieur pour fermer",
            "Clique para prévia · Duplo clique ou clique fora para concluir",
            "Önizleme için tıklayın · Bitirmek için çift tıklayın",
            "انقر للمعاينة الفورية · نقر مزدوج أو خارجي للإغلاق",
            "लाइव प्रीव्यू के लिए क्लिक करें · पूरा करने पर बाहर क्लिक करें"
        ),
        "‹ 上页": pack("‹ Prev", "‹ 前へ", "‹ Zurück", "‹ Ant.", "‹ Préc.", "‹ Ant.", "‹ Önceki", "‹ السابق", "‹ पिछला"),
        "下页 ›": pack("Next ›", "次へ ›", "Weiter ›", "Sig. ›", "Suiv. ›", "Próx. ›", "Sonraki ›", "التالي ›", "अगला ›"),
        "关于 Nous": pack("About Nous", "Nous について", "Über Nous", "Acerca de Nous", "À propos de Nous", "Sobre o Nous", "Nous Hakkında", "حول Nous", "Nous के बारे में"),
        "检查更新…": pack("Check for Updates…", "アップデートを確認…", "Nach Updates suchen…", "Buscar actualizaciones…", "Rechercher des mises à jour…", "Buscar Atualizações…", "Güncellemeleri Denetle…", "التحقق من التحديثات…", "अपडेट जाँचें…"),
        "设置…": pack("Settings…", "設定…", "Einstellungen…", "Ajustes…", "Réglages…", "Ajustes…", "Ayarlar…", "الإعدادات…", "सेटिंग्स…"),
        "菜单栏图标…": pack("Menu Bar Icons…", "メニューバーアイコン…", "Menüleisten-Icons…", "Iconos de barra…", "Icônes de barre…", "Ícones da Barra…", "Menü Çubuğu İkonları…", "أيقونات شريط القوائم…", "मेन्यू बार आइकन…"),
        "本地 Token 花费…": pack("Local Token Spend…", "ローカル Token 消費…", "Lokale Token-Kosten…", "Gasto local de tokens…", "Dépenses Token locales…", "Gasto Local de Tokens…", "Yerel Token Harcaması…", "إنفاق التوكن المحلي…", "लोकल टोकन खर्च…"),
        "隐藏 Nous": pack("Hide Nous", "Nous を非表示", "Nous ausblenden", "Ocultar Nous", "Masquer Nous", "Ocultar Nous", "Nous’u Gizle", "إخفاء Nous", "Nous छुपाएँ"),
        "隐藏其他": pack("Hide Others", "ほかを非表示", "Andere ausblenden", "Ocultar otros", "Masquer les autres", "Ocultar Outros", "Diğerlerini Gizle", "إخفاء الآخرين", "अन्य छुपाएँ"),
        "全部显示": pack("Show All", "すべてを表示", "Alle einblenden", "Mostrar todo", "Tout afficher", "Mostrar Tudo", "Tümünü Göster", "إظهار الكل", "सभी दिखाएँ"),
        "退出 Nous": pack("Quit Nous", "Nous を終了", "Nous beenden", "Salir de Nous", "Quitter Nous", "Encerrar Nous", "Nous’tan Çık", "إنهاء Nous", "Nous बंद करें"),
        "编辑": pack("Edit", "編集", "Bearbeiten", "Edición", "Édition", "Editar", "Düzen", "تحرير", "संपादन"),
        "撤销": pack("Undo", "取り消す", "Widerrufen", "Deshacer", "Annuler", "Desfazer", "Geri Al", "تراجع", "पूर्ववत"),
        "重做": pack("Redo", "やり直す", "Wiederholen", "Rehacer", "Rétablir", "Refazer", "Yinele", "إعادة", "पुनः करें"),
        "剪切": pack("Cut", "カット", "Ausschneiden", "Cortar", "Couper", "Cortar", "Kes", "قص", "काटें"),
        "拷贝": pack("Copy", "コピー", "Kopieren", "Copiar", "Copier", "Copiar", "Kopyala", "نسخ", "कॉपी"),
        "粘贴": pack("Paste", "ペースト", "Einsetzen", "Pegar", "Coller", "Colar", "Yapıştır", "لصق", "पेस्ट"),
        "粘贴并匹配样式": pack("Paste and Match Style", "ペーストしてスタイルを合わせる", "Einsetzen und Stil anpassen", "Pegar con el mismo estilo", "Coller et adapter le style", "Colar com o Mesmo Estilo", "Yapıştır ve Stili Eşleştir", "لصق ومطابقة النمط", "पेस्ट व स्टाइल मिलाएँ"),
        "删除": pack("Delete", "削除", "Löschen", "Eliminar", "Supprimer", "Apagar", "Sil", "حذف", "हटाएँ"),
        "全选": pack("Select All", "すべてを選択", "Alles auswählen", "Seleccionar todo", "Tout sélectionner", "Selecionar Tudo", "Tümünü Seç", "تحديد الكل", "सभी चुनें"),
        "窗口": pack("Window", "ウインドウ", "Fenster", "Ventana", "Fenêtre", "Janela", "Pencere", "نافذة", "विंडो"),
        "关闭窗口": pack("Close Window", "ウインドウを閉じる", "Fenster schließen", "Cerrar ventana", "Fermer la fenêtre", "Fechar Janela", "Pencereyi Kapat", "إغلاق النافذة", "विंडो बंद करें"),
        "最小化": pack("Minimize", "しまう", "Im Dock ablegen", "Minimizar", "Placer dans le Dock", "Minimizar", "Simge Durumuna Küçült", "تصغير", "मिनिमाइज़"),

        // MARK: Token Spend & Quota Status
        "今日": pack("Today", "今日", "Heute", "Hoy", "Jour", "Hoje", "Bugün", "اليوم", "आज"),
        "7天": pack("7d", "7日", "7T", "7d", "7j", "7d", "7g", "7أ", "7दि"),
        "30天": pack("30d", "30日", "30T", "30d", "30j", "30d", "30g", "30ي", "30दि"),
        "今年": pack("Year", "今年", "Jahr", "Año", "Année", "Ano", "Yıl", "السنة", "वर्ष"),
        "今天": pack("Today", "今日", "Heute", "Hoy", "Aujourd’hui", "Hoje", "Bugün", "اليوم", "आज"),
        "近 7 天": pack("Last 7 Days", "過去 7 日間", "Letzte 7 Tage", "Últimos 7 días", "7 derniers jours", "Últimos 7 dias", "Son 7 Gün", "آخر 7 أيام", "पिछले 7 दिन"),
        "近 30 天": pack("Last 30 Days", "過去 30 日間", "Letzte 30 Tage", "Últimos 30 días", "30 derniers jours", "Últimos 30 dias", "Son 30 Gün", "آخر 30 يوماً", "पिछले 30 दिन"),
        "今年累计": pack("This Year", "今年の累計", "Dieses Jahr", "Este año", "Cette année", "Este ano", "Bu Yıl", "هذا العام", "इस वर्ष"),
        "全部历史": pack("All Time", "全期間", "Gesamtzeitraum", "Todo el historial", "Tout l’historique", "Todo o período", "Tüm Zamanlar", "كل السجل", "पूरा इतिहास"),
        "按工具": pack("Tools", "ツール別", "Tools", "Apps", "Outils", "Apps", "Araçlar", "الأدوات", "टूल्स"),
        "按账号": pack("Accounts", "アカウント", "Konten", "Cuentas", "Comptes", "Contas", "Hesaplar", "الحسابات", "खाते"),
        "主力模型": pack("Top Models", "主力モデル", "Top-Modelle", "Modelos top", "Modèles clés", "Modelos top", "Ana Modeller", "أبرز النماذج", "शीर्ष मॉडल"),
        "牌价折算": pack("API Equiv.", "API 換算", "API-Äquiv.", "Equiv. API", "Équiv. API", "Equiv. API", "API Karşılığı", "مكافئ API", "API समतुल्य"),
        "详表与校验 ↗": pack("Audit Sheet ↗", "明細と監査 ↗", "Prüfbericht ↗", "Auditoría ↗", "Audit & détail ↗", "Auditoria ↗", "Denetim Tablosu ↗", "جدول التدقيق ↗", "ऑडिट शीट ↗"),
        "本地 Token 花费与统计校验": pack("Local Token Spend & Dedup Audit", "ローカル Token 消費と重複排除監査", "Lokale Token-Kosten & Deduplizierungsprüfung", "Gasto local de tokens y auditoría", "Dépenses Token locales & audit", "Gasto local de tokens e auditoria", "Yerel Token Harcaması ve Denetim", "إنفاق التوكن المحلي والتدقيق", "लोकल टोकन खर्च व ऑडिट"),
        "本机直读日志 · 按公开 API 牌价折算": pack(
            "100% local logs · public API list-price equivalent",
            "100% ローカルログ解析 · 公開 API 定価換算",
            "100 % lokale Logs · öffentlicher API-Listenpreis",
            "100 % registros locales · equivalente a tarifa API pública",
            "100 % journaux locaux · équivalent tarif public API",
            "100% logs locais · equivalente ao preço público de API",
            "%100 yerel günlükler · resmi API liste fiyatı karşılığı",
            "سجلات محلية 100% · مكافئ السعر الرسمي لواجهة API",
            "100% लोकल लॉग · सार्वजनिक API मूल्य समतुल्य"
        ),
        "正在汇总本机日志…": pack("Scanning local logs…", "ローカルログを集計中…", "Scanne lokale Logs…", "Analizando registros locales…", "Analyse des journaux locaux…", "Analisando logs locais…", "Yerel günlükler taranıyor…", "جارٍ فحص السجلات المحلية…", "लोकल लॉग स्कैन जारी…"),
        "正在汇总本地 Token 记录…": pack("Aggregating local token ledger…", "ローカル Token 履歴を集計中…", "Lokale Token-Einträge werden summiert…", "Sumando registros locales de tokens…", "Agrégation locale des tokens…", "Somando registros locais de tokens…", "Yerel token kayıtları toplanıyor…", "جارٍ تجميع سجلات التوكن…", "लोकल टोकन रिकॉर्ड जुड़ रहे हैं…"),
        "有效 Token": pack("Effective Tokens", "有効 Token", "Effektive Tokens", "Tokens efectivos", "Tokens effectifs", "Tokens efetivos", "Etkin Token", "التوكن الفعلي", "प्रभावी टोकन"),
        "Prompt 缓存": pack("Prompt Cache", "Prompt キャッシュ", "Prompt-Cache", "Caché Prompt", "Cache Prompt", "Cache Prompt", "Prompt Önbelleği", "ذاكرة التلقين", "प्रॉम्प्ट कैश"),
        "活跃节奏": pack("Active Cadence", "稼働ペース", "Aktiver Rhythmus", "Ritmo activo", "Rythme actif", "Ritmo ativo", "Aktif Ritim", "وتيرة النشاط", "सक्रिय लय"),
        "多账号分类统计": pack("Multi-Account Ledger", "マルチアカウント集計", "Multi-Account-Buch", "Libro multicuenta", "Registre multi-comptes", "Livro multicontas", "Çok Hesaplı Defter", "دفتر الحسابات المتعددة", "मल्टी-अकाउंट लेजर"),
        "同号去重 · 跨号累计 · 切换不丢": pack(
            "Per-account dedup · Preserved across account switches",
            "同一アカウント重複排除 · 切替後も履歴を保持",
            "Pro Konto dedupliziert · Bleibt beim Wechsel erhalten",
            "Sin duplicados · Se conserva al cambiar de cuenta",
            "Dédupliqué par compte · Conservé lors des bascules",
            "Sem duplicatas · Preservado ao trocar de conta",
            "Hesap bazlı tekilleştirme · Geçişlerde korunur",
            "منع التكرار لكل حساب · محفوظ عند التبديل",
            "प्रति खाता डुप्लिकेट-मुक्त · खाता बदलने पर सुरक्षित"
        ),
        "当前": pack("Active", "現在", "Aktiv", "Activa", "Actif", "Ativa", "Aktif", "نشط", "सक्रिय"),
        "低": pack("Low", "低", "Wenig", "Bajo", "Bas", "Baixo", "Düşük", "منخفض", "कम"),
        "高": pack("High", "高", "Viel", "Alto", "Haut", "Alto", "Yüksek", "مرتفع", "अधिक"),
        "16 周前": pack("16w ago", "16週前", "vor 16 Wo.", "hace 16 sem", "il y a 16 sem.", "16 sem atrás", "16 hf önce", "قبل 16 أسبوعاً", "16 सप्त. पूर्व"),
        "8 周前": pack("8w ago", "8週前", "vor 8 Wo.", "hace 8 sem", "il y a 8 sem.", "8 sem atrás", "8 hf önce", "قبل 8 أسابيع", "8 सप्त. पूर्व"),
        "即将重置": pack("Resetting soon", "まもなくリセット", "Reset in Kürze", "Reiniciando pronto", "Réinit. imminente", "Reiniciando já", "Yakında sıfırlanır", "يُصفّر قريباً", "शीघ्र रीसेट"),
        "未消耗": pack("Unused", "未使用", "Unbenutzt", "Sin uso", "Inutilisé", "Sem uso", "Kullanılmadı", "غير مستخدم", "अप्रयुक्त"),
        "暂无额度数据": pack("No quota data yet", "残り枠データなし", "Keine Kontingentdaten", "Sin datos de cuota", "Aucune donnée de quota", "Sem dados de cota", "Kota verisi yok", "لا توجد بيانات حصة", "अभी कोटा डेटा नहीं"),
        "探测中": pack("Probing…", "取得中…", "Prüfe…", "Consultando…", "Sonde…", "Consultando…", "Sorgulanıyor…", "جارٍ الفحص…", "जाँच…"),
        "等待探测": pack("Waiting to probe", "取得待機中", "Warte auf Abfrage", "En espera", "En attente", "Aguardando", "Bekleniyor", "بانتظار الفحص", "प्रतीक्षा में"),
        "需登录": pack("Sign-in required", "要ログイン", "Anmeldung nötig", "Requiere sesión", "Connexion requise", "Requer login", "Giriş gerekli", "يلزم الدخول", "साइन-इन आवश्यक"),
        "正在读取…": pack("Reading…", "読み取り中…", "Lese…", "Leyendo…", "Lecture…", "Lendo…", "Okunuyor…", "جارٍ القراءة…", "पढ़ा जा रहा है…"),
        "全部": pack("All", "すべて", "Alle", "Todos", "Tous", "Todos", "Tümü", "الكل", "सभी"),
        "自研大模型 · 官方套餐与消费端": pack("Foundation Models & Official Subscriptions", "基盤モデル・公式サブスクリプション", "Basismodelle & Offizielle Abos", "Modelos fundacionales y suscripciones", "Modèles fondation & abonnements", "Modelos base e assinaturas", "Temel Modeller ve Abonelikler", "النماذج الأساسية والاشتراكات", "फाउंडेशन मॉडल व सब्सक्रिप्शन"),
        "API 余额与聚合网关": pack("API Balance & Self-Hosted Gateways", "API 残高 & ゲートウェイ", "API-Guthaben & Gateways", "Saldo API y pasarelas", "Solde API & passerelles", "Saldo de API e gateways", "API Bakiyesi ve Ağ Geçitleri", "رصيد API والبوابات", "API बैलेंस व गेटवे"),
    ]
}
