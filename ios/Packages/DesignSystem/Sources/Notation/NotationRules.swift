import Foundation

/// The Swift half of `lib/notation.js`: ASCII and LaTeX slips to the contract
/// in docs/r2-fixes/NOTATION.md ("H2O" → "H₂O", "x^2" → "x²",
/// "\frac{3}{4}" → "3/4", "->" → "→"). Same rules, same order, same names, so
/// the two can be read side by side; `tests/fixtures/notation/strings.json`
/// and `parity.json` hold them to the same answers. Change them together.
///
/// Views use `NotationText`, not this.
enum NotationRules {
    // MARK: - Characters

    static let sub: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "−": "₋", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "m": "ₘ", "n": "ₙ", "o": "ₒ", "t": "ₜ", "x": "ₓ",
    ]
    static let sup: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "−": "⁻", "(": "⁽", ")": "⁾",
        "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ", "e": "ᵉ", "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "i": "ⁱ", "j": "ʲ",
        "k": "ᵏ", "l": "ˡ", "m": "ᵐ", "n": "ⁿ", "o": "ᵒ", "p": "ᵖ", "r": "ʳ", "s": "ˢ", "t": "ᵗ", "u": "ᵘ",
        "v": "ᵛ", "w": "ʷ", "x": "ˣ", "y": "ʸ", "z": "ᶻ",
    ]
    static let fromSub = reversed(sub)
    static let fromSup = reversed(sup)

    private static func reversed(_ map: [Character: Character]) -> [Character: Character] {
        var out: [Character: Character] = [:]
        for (key, value) in map where key != "−" { out[value] = key }
        return out
    }

    private static func mapAll(_ text: String, _ map: [Character: Character]) -> String? {
        guard !text.isEmpty else { return nil }
        var out = ""
        for c in text {
            guard let mapped = map[c] else { return nil }
            out.append(mapped)
        }
        return out
    }

    private static func digitsToSub(_ text: String) -> String {
        String(text.map { $0.isASCII && $0.isNumber ? sub[$0] ?? $0 : $0 })
    }

    static func subToDigits(_ text: String) -> String {
        String(text.map { ("₀"..."₉").contains($0) ? fromSub[$0] ?? $0 : $0 })
    }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func unspaced(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    /// An exponent's text as superscript characters, or "^(…)" when it has none.
    private static func superscript(_ raw: String) -> String {
        var body = trim(raw)
        if wholeParens.matches(body) { body = trim(String(body.dropFirst().dropLast())) }
        if body.isEmpty { return "" }
        if body == "°" || body == "∘" { return "°" }
        if body == "′" { return "′" }
        return mapAll(unspaced(body), sup) ?? "^(\(body))"
    }

    private static func subscripted(_ raw: String) -> String {
        let body = trim(raw)
        if body.isEmpty { return "" }
        if let mapped = mapAll(unspaced(body), sub) { return mapped }
        return asciiWord.matches(body) ? "_\(body)" : " (\(body))"
    }

    private static let wholeParens = Pattern(#"^\([^()]*\)\z"#)
    private static let asciiWord = Pattern(#"^[A-Za-z0-9]+\z"#)

    // MARK: - Chemistry

    private static let elements = Set(("H He Li Be B C N O F Ne Na Mg Al Si P S Cl Ar K Ca Sc Ti V Cr Mn Fe Co Ni Cu Zn Ga Ge As Se Br Kr "
        + "Rb Sr Y Zr Nb Mo Tc Ru Rh Pd Ag Cd In Sn Sb Te I Xe Cs Ba La Ce Pr Nd Pm Sm Eu Gd Tb Dy Ho Er Tm Yb Lu Hf Ta W Re "
        + "Os Ir Pt Au Hg Tl Pb Bi Po At Rn Fr Ra Ac Th Pa U Np Pu").split(separator: " ").map(String.init))

    /// Atoms in one formula ("Al2O3", "Ca(OH)₂"), as [element: count], or nil.
    static func parseFormula(_ formula: String) -> [String: Int]? {
        let src = Array(subToDigits(formula))
        guard !src.isEmpty, src.count <= 40 else { return nil }
        var i = 0
        func group(_ depth: Int) -> [String: Int]? {
            var counts: [String: Int] = [:]
            while i < src.count, src[i] != ")" {
                var part: [String: Int]
                if src[i] == "(" {
                    if depth > 2 { return nil }
                    i += 1
                    guard let inner = group(depth + 1), i < src.count, src[i] == ")" else { return nil }
                    part = inner
                    i += 1
                } else {
                    var symbol = String(src[i])
                    if src[i].isASCII, src[i].isUppercase, i + 1 < src.count, src[i + 1].isASCII, src[i + 1].isLowercase {
                        symbol.append(src[i + 1])
                    }
                    guard elements.contains(symbol) else { return nil }
                    i += symbol.count
                    part = [symbol: 1]
                }
                var digits = ""
                while i < src.count, src[i].isASCII, src[i].isNumber { digits.append(src[i]); i += 1 }
                if digits.hasPrefix("0") { return nil }
                let times = digits.isEmpty ? 1 : (Int(digits) ?? 1)
                for (element, count) in part {
                    counts[element, default: 0] += count.multipliedReportingOverflow(by: times).partialValue
                }
            }
            return counts.isEmpty ? nil : counts
        }
        guard let out = group(0), i == src.count else { return nil }
        return out
    }

    /// Formulas of a school course, read as formulas wherever they stand.
    private static let known = Set(("H2 N2 O2 O3 Cl2 Br2 H2O H2O2 CO2 NO2 N2O N2O4 N2O5 SO2 SO3 NH3 N2H4 CH4 C2H2 C2H4 C2H6 C3H6 C3H8 C4H8 C4H10 "
        + "C5H12 C6H6 C6H12 C6H14 C7H16 C8H18 CH3OH C2H5OH C6H12O6 C12H22O11 CH2O CH3COOH HC2H3O2 H2SO4 H2SO3 H2CO3 H3PO4 HNO3 HNO2 HClO4 HClO3 H2S "
        + "NaNO3 Na2CO3 NaHCO3 Na2SO4 Na2O Na3PO4 KNO3 K2CO3 K2SO4 KMnO4 K2Cr2O7 KClO3 K2O CaCO3 CaCl2 CaSO4 Ca(OH)2 CaF2 "
        + "MgCl2 MgSO4 Mg(OH)2 MgF2 MgCO3 BaCl2 BaSO4 Ba(OH)2 AlCl3 Al2O3 Al(OH)3 Al2(SO4)3 FeCl2 FeCl3 Fe2O3 Fe3O4 FeSO4 "
        + "CuSO4 CuCl2 Cu2O AgNO3 ZnCl2 ZnSO4 PbO2 PbI2 Pb(NO3)2 MnO2 SiO2 TiO2 SiCl4 CCl4 CHCl3 CH3Cl CF4 BF3 BCl3 PCl3 PCl5 SF6 SF4 XeF4 "
        + "NH4Cl NH4NO3 (NH4)2SO4 NH4OH LiAlH4 NaBH4 FADH2").split(separator: " ").map(String.init))
    private static let diatomic: Set<String> = ["H2", "N2", "O2", "O3", "F2", "Cl2", "Br2", "I2", "S8", "P4"]
    /// Parse as elements but are something else on a student's screen.
    private static let notFormulas = Pattern(
        #"^(?:B2[BCGE]|C2[CB]|P2P|O2O|H[0-9]{1,2}N[0-9]{1,2}|PS[0-9]|USB[0-9]?|HW[0-9]|CS[0-9]+|ISO[0-9]+|BIO[0-9]+|COP[0-9]+|NBC[0-9]*|BBC[0-9]*|CBS[0-9]*|CNN[0-9]*|UN[0-9]+|HBO[0-9]*|WIFI[0-9]|PC[0-9]|SAT[0-9]*|IB[0-9]|PB[0-9]|BY[0-9]+|IN[0-9]+|WWI*[0-9]*|CO[0-13-9][0-9]*|NO1|PIN[0-9]+|OS[0-9]+|IOS[0-9]+|IPV[0-9]|UNO[0-9]*|HP[0-9]+|SN[12]|I2C)\z"#,
        .caseInsensitive)

    /// JavaScript's `\b` before and after a word: only ASCII letters, digits
    /// and "_" are word characters there. ICU's `\b` and `\w` know every
    /// script, so "電子ions" would hide the "ions" lib/notation.js finds.
    private static let wordStart = "(?<![A-Za-z0-9_])"
    private static let wordEnd = "(?![A-Za-z0-9_])"

    private static let chemistryWords = Pattern(
        wordStart
            + #"(?:mol|moles?|molar(?:ity)?|stoichiomet[A-Za-z0-9_]*|react(?:s|ed|ion|ions|ant|ants|ing)?|molecul[A-Za-z0-9_]*|atoms?|ions?|ionic|covalent|oxid[A-Za-z0-9_]*|reduc(?:ed|tion|ing agent)|compounds?|chem[A-Za-z0-9_]*|acids?|acidic|pH|electrolytes?|electrons?|precipitat[A-Za-z0-9_]*|potassium|sodium|calcium|combustion|solubility|limiting reagent)"#
            + wordEnd + #"|[A-Z][a-z]?[₂-₉]|[A-Za-z0-9₂-₉][⁺⁻](?![⁰¹²³⁴⁵⁶⁷⁸⁹ⁿˣ])"#)

    static func isChemistry(_ text: String) -> Bool { chemistryWords.matches(text) }

    static func isFormula(_ token: String, chemistry: Bool, charged: Bool = false) -> Bool {
        let ascii = subToDigits(token)
        if notFormulas.matches(ascii) { return false }
        guard let atoms = parseFormula(ascii) else { return false }
        if known.contains(ascii) { return true }
        if !chemistry && !charged { return false }
        let numbers = ascii.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        if numbers.contains(where: { $0 < 2 || $0 > 60 }) { return false }
        return atoms.count > 1 || diatomic.contains(ascii) || (charged && ascii == "Hg2")
    }

    private struct Ion { let text: String; let always: Bool }

    /// Ions written with a bare charge ("Ca2+", "SO42-", "OH-").
    private static let ions: [String: Ion] = {
        var out: [String: Ion] = [:]
        func add(_ list: String, _ charge: String, always: Bool = true) {
            for formula in list.split(separator: " ").map(String.init) {
                out[formula + charge] = Ion(text: digitsToSub(formula) + String(charge.map { sup[$0] ?? $0 }), always: always)
            }
        }
        add("Na Li Ag Rb Cs NH4 H3O", "+")
        add("H K Cu", "+", always: false)
        add("Mg Ca Sr Ba Fe Cu Zn Mn Ni Co Sn Pb Hg Cd", "2+")
        add("Al Fe Cr", "3+")
        add("Cl Br OH NO3 NO2 HCO3 CN MnO4 ClO ClO2 ClO3 ClO4 HSO4 HSO3 H2PO4 CH3COO C2H3O2", "-")
        add("F I", "-", always: false)
        add("SO4 SO3 CO3 HPO4 CrO4 Cr2O7 S2O3 C2O4", "2-")
        add("PO4 PO3 AsO4", "3-")
        return out
    }()
    private static let ionPattern: Pattern = {
        // Longest first; equal lengths in a fixed order, so every launch matches alike.
        let names = ions.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
            .map { $0.replacingOccurrences(of: "+", with: "\\+") }
            .joined(separator: "|")
        return Pattern("(?<![A-Za-z0-9_])([0-9]{0,3})(\(names))(?![A-Za-z0-9+\\->−])")
    }()

    private static let formulaBody =
        #"(?:[A-Z][a-z]?[0-9₀-₉]{0,3}|\((?:[A-Z][a-z]?[0-9₀-₉]{0,3}){1,6}\)[0-9₀-₉]{0,3}){1,12}"#
    private static let formulaPattern = Pattern(
        #"(?<![A-Za-z0-9_$#@.₀-₉])([0-9]{0,3})("# + formulaBody + #")(?![A-Za-z0-9_₀-₉])"#)

    // MARK: - LaTeX

    private static let latexSymbols: [String: String] = [
        "times": "×", "cdot": "·", "div": "÷", "pm": "±", "mp": "∓", "ast": "×", "le": "≤", "leq": "≤", "leqslant": "≤",
        "ge": "≥", "geq": "≥", "geqslant": "≥", "ne": "≠", "neq": "≠", "approx": "≈", "equiv": "≡", "sim": "~",
        "propto": "∝", "infty": "∞", "degree": "°", "circ": "°", "prime": "′", "angle": "∠", "perp": "⊥", "parallel": "∥",
        "cong": "≅", "therefore": "∴", "because": "∵", "in": "∈", "cup": "∪", "cap": "∩", "subset": "⊂", "emptyset": "∅",
        "to": "→", "rightarrow": "→", "longrightarrow": "→", "leftarrow": "←", "Rightarrow": "⇒", "implies": "⇒",
        "iff": "⇔", "leftrightarrow": "↔", "rightleftharpoons": "⇌", "leftrightharpoons": "⇌", "uparrow": "↑", "downarrow": "↓",
        "sum": "Σ", "prod": "∏", "int": "∫", "partial": "∂", "nabla": "∇", "ldots": "…", "cdots": "…", "dots": "…", "bullet": "•",
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π", "rho": "ρ",
        "sigma": "σ", "tau": "τ", "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ",
        "Omega": "Ω",
    ]
    private static let spaced: Set<String> = [
        "times", "ast", "div", "to", "rightarrow", "longrightarrow", "leftarrow", "Rightarrow", "implies", "iff",
        "leftrightarrow", "rightleftharpoons", "leftrightharpoons", "le", "leq", "leqslant", "ge", "geq", "geqslant",
        "ne", "neq", "approx", "equiv",
    ]
    private static let symbolPattern: Pattern = {
        let names = latexSymbols.keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }.joined(separator: "|")
        return Pattern(#"([ \t]{0,4})\\("# + names + #")(?![A-Za-z])([ \t]{0,4})"#)
    }()
    private static let degreePattern = Pattern(#"\^\s*\\(?:circ|degree)(?![A-Za-z])"#)
    private static let functionPattern = Pattern(
        #"\\(sin|cos|tan|sec|csc|cot|arcsin|arccos|arctan|log|ln|exp|lim|max|min|gcd|det|mod)(?![A-Za-z])"#)

    private static let sumLike = Pattern(#"[\s+\-−=·×÷/]"#)
    private static let singleTerm = Pattern(#"^(?:[0-9]+(?:\.[0-9]+)?|[A-Za-zα-ωΑ-Ω])[⁰¹²³⁴⁵⁶⁷⁸⁹₀-₉]*\z"#)
    private static let word = Pattern(#"^[A-Za-z]{2,}\z"#)
    private static let rootTerm = Pattern(#"^(?:[0-9]+(?:\.[0-9]+)?|[A-Za-zα-ω])\z"#)

    private static func over(_ text: String) -> String {
        let t = trim(text)
        let unsigned = t.hasPrefix("-") || t.hasPrefix("−") ? String(t.dropFirst()) : t
        return wholeParens.matches(t) || !sumLike.matches(unsigned) ? t : "(\(t))"
    }

    /// "/2a" reads as "/2, times a": only one number or one letter stands alone.
    private static func under(_ text: String) -> String {
        let t = trim(text)
        return wholeParens.matches(t) || singleTerm.matches(t) || word.matches(t) ? t : "(\(t))"
    }

    private static func root(_ sign: String, _ text: String) -> String {
        let t = trim(text)
        if wholeParens.matches(t) { return sign + t }
        return rootTerm.matches(t) ? sign + t : "\(sign)(\(t))"
    }

    private static func symbols(_ text: String) -> String {
        var s = degreePattern.replace(in: text) { _ in "°" }
        s = symbolPattern.replace(in: s) { m in
            let name = m[2]
            let mark = latexSymbols[name] ?? name
            return spaced.contains(name) ? " \(mark) " : m[1] + mark + (name == "Delta" ? "" : m[3])
        }
        return functionPattern.replace(in: s) { $0[1] }
    }

    private static let thousands = Pattern(#"\{,\}"#)
    private static let looseBraces = Pattern(#"(?<![\\^_A-Za-z\]}])\{([^{}\\]*)\}"#)
    private static func stripMathBraces(_ text: String) -> String {
        looseBraces.replace(in: thousands.replace(in: text) { _ in "," }) { $0[1] }
    }

    private static let brokenEscapes: [(Pattern, String)] = [
        // JSON.parse turns an unescaped "\frac" into a form feed + "rac", "\times" into a tab + "imes"…
        (Pattern(#"\x0C(?=rac(?![A-Za-z0-9_]))"#), "\\f"),
        (Pattern(#"\t(?=imes(?![A-Za-z0-9_])|ext\{|heta(?![A-Za-z0-9_]))"#), "\\t"),
        (Pattern(#"\x08(?=eta(?![A-Za-z0-9_])|egin\{)"#), "\\b"),
        (Pattern(#"\r(?=(?:ightarrow|ho|ightleftharpoons)(?![A-Za-z0-9_]))"#), "\\r"),
    ]
    private static let aligned = Pattern(#"\\begin\{(aligned|align\*?|gathered|gather\*?|equation\*?|split)\}([\s\S]*?)\\end\{\1\}"#)
    private static let displayBrackets = Pattern(#"\\\[([\s\S]*?)\\\]"#)
    private static let inlineParens = Pattern(#"\\\(([\s\S]*?)\\\)"#)
    private static let displayDollars = Pattern(#"\$\$([^$]+)\$\$"#)
    // Pandoc's rule, so money is safe: no space inside the dollars, no digit
    // after them, and something mathematical between them.
    private static let inlineDollars = Pattern(#"(?<![\\$A-Za-z0-9_])\$(?=\S)([^$\n]{1,200}?)(?<=\S)\$(?![0-9$])"#)
    private static let mathInDollars = Pattern(#"[\\^_={}<>+]|^[A-Za-z]\z|^[0-9]+[A-Za-z]\z|^-?[0-9]+(?:\.[0-9]+)?\z"#)
    private static let sizing = Pattern(#"\\(?:left|right|big|Big|bigg|Bigg|displaystyle|textstyle|limits|nolimits)(?![A-Za-z])[ \t]?"#)
    private static let quad = Pattern(#"\\(?:quad|qquad)(?![A-Za-z])"#)
    private static let thinSpace = Pattern(#"\\[,;:! ](?=\S|\z)"#)
    private static let escapedMark = Pattern(#"\\([%$#\&_])"#)
    private static let labelledArrow = Pattern(#"\\x(?:right|left)arrow(?:\[[^\]]*\])?\{([^{}]*)\}"#)
    private static let textCommand = Pattern(#"\\(?:text|textbf|textit|mathrm|mathbf|mathit|mathsf|operatorname|mbox|ce|boxed)\{([^{}]*)\}"#)
    private static let bracedScript = Pattern(#"([\^_])\{([^{}]*)\}"#)
    private static let fraction = Pattern(#"\\[dtc]?frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}"#)
    private static let shortFraction = Pattern(#"\\[dtc]?frac\s*([0-9])\s*([0-9])"#)
    private static let cubeRoot = Pattern(#"\\sqrt\s*\[3\]\s*\{([^{}]*)\}"#)
    private static let nthRoot = Pattern(#"\\sqrt\s*\[([^\]]*)\]\s*\{([^{}]*)\}"#)
    private static let squareRoot = Pattern(#"\\sqrt\s*\{([^{}]*)\}"#)
    private static let bareRoot = Pattern(#"\\sqrt\s*([0-9]|[a-z](?![a-z]))"#)
    private static let lineBreak = Pattern(#"\\\\[ \t]*"#)
    private static let wideGap = Pattern(#"(\S) {2,}(?=\S)"#)
    private static let blanks = Pattern(#"[ \t]+"#)

    private static func fromLatex(_ text: String) -> String {
        var s = text
        for (pattern, fixed) in brokenEscapes { s = pattern.replace(in: s) { _ in fixed } }
        guard s.contains("\\") || s.contains("$") else { return s }
        s = aligned.replace(in: s) { m in
            m[2].replacingOccurrences(of: "&", with: " ")
                .components(separatedBy: "\\\\")
                .map { trim(blanks.replace(in: $0) { _ in " " }) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }
        s = displayBrackets.replace(in: s) { trim($0[1]) }
        s = inlineParens.replace(in: s) { trim($0[1]) }
        s = displayDollars.replace(in: s) { stripMathBraces(trim($0[1])) }
        s = inlineDollars.replace(in: s) { mathInDollars.matches($0[1]) ? stripMathBraces($0[1]) : $0[0] }
        guard s.contains("\\") else { return s }
        s = sizing.replace(in: s) { _ in "" }
        s = quad.replace(in: s) { _ in "  " }
        s = thinSpace.replace(in: s) { _ in " " }
        s = escapedMark.replace(in: s) { $0[1] }
        // Innermost braces first: each round removes one level.
        for _ in 0..<8 {
            let before = s
            s = labelledArrow.replace(in: s) { trim($0[1]).isEmpty ? " → " : " → (\(trim($0[1]))) " }
            s = textCommand.replace(in: s) { $0[1] }
            s = bracedScript.replace(in: s) { $0[1] == "^" ? superscript(symbols($0[2])) : subscripted(symbols($0[2])) }
            s = fraction.replace(in: s) { "\(over(symbols($0[1])))/\(under(symbols($0[2])))" }
            s = shortFraction.replace(in: s) { "\($0[1])/\($0[2])" }
            s = cubeRoot.replace(in: s) { root("∛", symbols($0[1])) }
            s = nthRoot.replace(in: s) { "(\(trim(symbols($0[2]))))^(1/\(trim($0[1])))" }
            s = squareRoot.replace(in: s) { root("√", symbols($0[1])) }
            s = bareRoot.replace(in: s) { "√\($0[1])" }
            if s == before { break }
        }
        return wideGap.replace(in: lineBreak.replace(in: symbols(s)) { _ in "\n" }) { "\($0[1]) " }
    }

    // MARK: - The rules, in order

    /// What a rule may ask about the text around the stretch it is changing.
    struct Context {
        var chemistry: Bool
        /// Text before the stretch, for "P1V1 … P2V2" (`isLabel`).
        var before = ""
    }

    private static let htmlSup = Pattern(#"<sup>([^<]{1,40})</sup>"#, .caseInsensitive)
    private static let htmlSub = Pattern(#"<sub>([^<]{1,40})</sub>"#, .caseInsensitive)
    /// Pandoc's H~2~O, which the chat's Markdown draws as a strikethrough.
    private static let tildeSub = Pattern(#"(?<=[A-Za-z)])~([0-9]{1,3})~"#)

    private static func htmlScript(_ text: String) -> String {
        var s = htmlSup.replace(in: text) { superscript($0[1]) }
        s = htmlSub.replace(in: s) { subscripted($0[1]) }
        return tildeSub.replace(in: s) { digitsToSub($0[1]) }
    }

    private static let ionCaret = Pattern(
        #"(?<![A-Za-z0-9_])([0-9]{0,3})("# + formulaBody
            + #"|e)\^(\{\s*[0-9]?\s*[+\-−]\s*\}|\(\s*[0-9]?\s*[+\-−]\s*\)|[0-9]?[+\-−])(?![0-9A-Za-z(])"#)

    private static func asciiCharge(_ text: String, _ context: Context) -> String {
        let s = ionCaret.replace(in: text) { m in
            guard m[2] == "e" || parseFormula(m[2]) != nil else { return m[0] }
            let charge = m[3].filter { !"{}()".contains($0) && !$0.isWhitespace }
            return m[1] + digitsToSub(m[2]) + superscript(charge)
        }
        return ionPattern.replace(in: s) { m in
            guard let ion = ions[m[2]], !(m[2] == "F-" && isGrade(m)) else { return m[0] }
            return ion.always || context.chemistry ? m[1] + ion.text : m[0]
        }
    }

    // A tower (2^3^2, x^y^z) keeps its outer exponent in parentheses. Between its
    // carets stands one number or one letter; in x^2y^3 the exponent ends at the 2.
    private static let tower = Pattern(#"(?<=[A-Za-z0-9)])\^([0-9]{1,6}|[A-Za-z])\^([0-9]{1,6}|[A-Za-z](?![A-Za-z]))"#)
    private static let caretPattern = Pattern(
        #"(?<=[\p{L}\p{N})\]₊₋₍₎⁺⁻⁽⁾′°|])\^(\{[^{}]*\}|\([^()\n]{1,40}\)|[+\-−]?[0-9]+\.[0-9]+|[+\-−]?[0-9]+|[+\-−]?[a-pr-z](?![A-Za-z]))"#)

    private static func caret(_ text: String) -> String {
        guard text.contains("^") else { return text }
        let s = tower.replace(in: text) { "^(\($0[1])^\($0[2]))" }
        return caretPattern.replace(in: s) { superscript(unbraced($0[1])) }
    }

    private static func unbraced(_ text: String) -> String {
        var t = text
        if t.hasPrefix("{") { t.removeFirst() }
        if t.hasSuffix("}") { t.removeLast() }
        return t
    }

    /// "H_2O", "C_6H_{12}O_6"
    private static let markedFormula = Pattern(
        #"(?<![A-Za-z_][0-9]{0,3})(?:[A-Z][a-z]?(?:_[0-9]{1,3}|_\{[0-9]{1,3}\})?){1,12}(?![A-Za-z0-9_{])"#)
    private static let subscriptPattern = Pattern(
        #"(?<![A-Za-z0-9_\\])([A-Za-zα-ωΑ-Ω]|[0-9][a-z]|log)_(\{[^{}]*\}|[0-9]{1,3}(?![A-Za-z0-9_])|[aeijkmnotx](?![A-Za-z0-9_]))"#)

    private static func asciiSubscript(_ text: String) -> String {
        guard text.contains("_") else { return text }
        let s = markedFormula.replace(in: text) { m in
            guard m[0].contains("_") else { return m[0] }
            let bare = m[0].filter { !"_{}".contains($0) }
            return parseFormula(bare) != nil ? digitsToSub(bare) : m[0]
        }
        return subscriptPattern.replace(in: s) { $0[1] + subscripted(unbraced($0[2])) }
    }

    private static let chargeAfter = Pattern(#"^[-−](?![A-Za-z0-9])|^\+(?![A-Za-z0-9\s])|^\+\s+(?:ions?|cations?)"# + wordEnd)
    private static let headingLevel = Pattern(#"^H[1-6]\z"#)
    private static let headingAfter = Pattern(#"^\s*(?:heading|header|tag|element|title)"# + wordEnd, .caseInsensitive)
    private static let superChargeAfter = Pattern(#"^[⁰¹²³⁴⁵⁶⁷⁸⁹]?[⁺⁻]"#)

    private static func asciiFormula(_ text: String, _ context: Context) -> String {
        formulaPattern.replace(in: text) { m in
            let token = m[2]
            guard token.contains(where: { $0.isASCII && $0.isNumber }) else { return m[0] }
            let after = m.after(12)
            // "O2-" could be an oxide or a superoxide: leave it for a person to read.
            if chargeAfter.matches(after) { return m[0] }
            if isLabel(in: context.before + text, token: token, after: after) { return m[0] }
            if headingLevel.matches(token), headingAfter.matches(after) { return m[0] }
            return isFormula(token, chemistry: context.chemistry, charged: superChargeAfter.matches(after))
                ? m[1] + digitsToSub(token) : m[0]
        }
    }

    private static let bothWays = Pattern(#" ?<[-=]{1,2}> ?"#)
    private static let bothWaysMark = Pattern(#"<[-=]{1,2}>"#)
    private static let arrow = Pattern(#"(?<![-<!])-{1,2}>"#)
    private static let fatArrow = Pattern(#"(?<=[A-Za-z0-9)₀-₉⁺⁻]\s?)=>(?=\s?[A-Z0-9])"#)

    private static func asciiArrow(_ text: String, _ context: Context) -> String {
        guard text.contains(">") else { return text }
        var s = bothWays.replace(in: text) { m in
            context.chemistry ? " ⇌ " : bothWaysMark.replace(in: m[0]) { _ in "↔" }
        }
        s = arrow.replace(in: s) { _ in "→" }
        if context.chemistry { s = fatArrow.replace(in: s) { _ in "→" } }
        return s
    }

    private static let operand =
        #"(?:[0-9]{1,12}(?:\.[0-9]{1,12})?[a-zA-Zπθ]{0,3}|[a-zA-Zπθ])[⁰¹²³⁴⁵⁶⁷⁸⁹ⁿᵐˣ₀₁₂₃₄₅₆₇₈₉]{0,6}"#
    private static let timesLetter = Pattern(#"(?<=[0-9]) x (?=[0-9.])"#)
    private static let starAfterNumber = Pattern(#"(?<=[0-9)])(?<!\*)( ?)\*(?!\*)\1(?=[0-9(]|[a-z](?![A-Za-z]))"#)
    private static let starBetween = Pattern(
        #"(?<=(?:^|[\s(=+−×·÷/√])"# + operand + #")( ?)\*\1(?="# + operand + #"(?![A-Za-z*'’]))"#)
    private static let lessOrEqual = Pattern(#"(?<=[A-Za-z0-9_)\s])<=(?=\s?[0-9(\-−a-z])"#)
    private static let moreOrEqual = Pattern(#"(?<=[A-Za-z0-9_)\s])>=(?=\s?[0-9(\-−a-z])"#)
    private static let notEqual = Pattern(#"(?<=[A-Za-z0-9_)] ?)!=(?= ?[0-9(\-−a-z])"#)
    private static let rootCall = Pattern(#"(?<![.A-Za-z0-9_])sqrt\(([^()\n]{1,60})\)"#)

    private static func asciiOperator(_ text: String) -> String {
        var s = timesLetter.replace(in: text) { _ in " × " }
        let marks = Marks(s)
        if marks.has("*") {
            s = starAfterNumber.replace(in: s) { $0.insideEmphasis ? $0[0] : " × " }
            s = starBetween.replace(in: s) { $0.insideEmphasis ? $0[0] : " × " }
        }
        if marks.has("=") {
            s = lessOrEqual.replace(in: s) { _ in "≤" }
            s = moreOrEqual.replace(in: s) { _ in "≥" }
            s = notEqual.replace(in: s) { _ in "≠" }
        }
        s = s.replacingOccurrences(of: "+/-", with: "±")
        return marks.has("(") ? rootCall.replace(in: s) { root("√", $0[1]) } : s
    }

    private static let equationMark = Pattern(#"[=≈≤≥→]"#)
    private static let minus = Pattern(
        #"(?<=(?:^|[\s(=+×·÷/√])"# + operand + #"|\)[⁰¹²³⁴⁵⁶⁷⁸⁹ⁿ]{0,4}) - (?=(?:"# + operand + #"(?![A-Za-z'’])|\(|√))"#)
    private static let negative = Pattern(#"(?<=(?:^|[^<>!=])(?:[=≈≤≥<>×÷/] ?|\())-(?=(?:[0-9]|[a-zπθ](?![A-Za-z])))"#)

    /// A hyphen is a minus only in a line with an equation in it: "pages 3-5"
    /// and "5 - 10 minutes" keep theirs.
    private static func asciiMinus(_ text: String) -> String {
        guard text.contains("-") else { return text }
        return lines(text).map { line in
            guard equationMark.matches(line) else { return line }
            return negative.replace(in: minus.replace(in: line) { _ in " − " }) { _ in "−" }
        }.joined(separator: "\n")
    }

    // MARK: - Judging a token by its surroundings

    private static let digitRun = Pattern(#"[0-9]+"#)
    private static let firstState = Pattern(#"^(?:[A-Z][a-z]?1){1,3}\z"#)
    private static let pairState = Pattern(#"^(?:[A-Z][a-z]?[0-9]){2}\z"#)
    private static let oneLetterState = Pattern(#"^[A-Z][0-9]\z"#)
    private static let equalsNumber = Pattern(#"^\s*=\s*[-−]?[0-9.]"#)
    private static let equalsAmount = Pattern(#"^\s*=\s*[0-9.]+\s*(?:mol|moles?|m?M|k?g|m?L|grams?|liters?)"# + wordEnd)

    /// "P2V2" beside "P1V1", "N2" beside "N1", "I2 = 0.5 A": the 2 counts a state,
    /// a trap or a generation, not atoms. "H2 = 5 mol" is still a formula.
    private static func isLabel(in text: String, token: String, after: String) -> Bool {
        let first = digitRun.replace(in: token) { _ in "1" }
        if firstState.matches(first), stands(first, in: text, wholeWord: true) { return true }
        // The other half of "P1V1 = P2V2", or of "F1 and F2" inside a longer token.
        if pairState.matches(token), stands(first, in: text, wholeWord: false) { return true }
        return oneLetterState.matches(token) && equalsNumber.matches(after) && !equalsAmount.matches(after)
    }

    /// Whether `word` (letters and digits) starts a word in `text`.
    private static func stands(_ word: String, in text: String, wholeWord: Bool) -> Bool {
        func joins(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        var from = text.startIndex
        while let range = text.range(of: word, range: from..<text.endIndex) {
            let clearBefore = range.lowerBound == text.startIndex || !joins(text[text.index(before: range.lowerBound)])
            let clearAfter = !wholeWord || range.upperBound == text.endIndex || !joins(text[range.upperBound])
            if clearBefore, clearAfter { return true }
            from = text.index(after: range.lowerBound)
        }
        return false
    }

    private static let ionWordAfter = Pattern(#"^\s*(?:ions?|anions?)"# + wordEnd)
    private static let gradeAfter = Pattern(#"^\s*(?:grade|on|in|for)"# + wordEnd)
    private static let gradeBefore = Pattern(wordStart + #"(?:an|got|gets?|grade)\s\z"#, .caseInsensitive)

    /// "an F- on the quiz" is a grade; "an F- ion" is fluoride.
    private static func isGrade(_ m: Pattern.Match) -> Bool {
        let after = m.after(12)
        return !ionWordAfter.matches(after) && (gradeAfter.matches(after) || gradeBefore.matches(m.before(8)))
    }

    // MARK: - Steps

    private static let stepMark = Pattern(#"[=→≈⇌]"#)
    private static let listOrTable = Pattern(#"^(?:[-*+>|#]\s?|[0-9]+[.)]\s|[A-Da-d][.)]\s|```)"#)
    private static let unitWords = Pattern(wordStart + "(?:mol|moles?|grams?|sin|cos|tan|log)" + wordEnd)
    private static let longWord = Pattern(#"[A-Za-z]{3,}"#)
    static let blockMarker = Pattern(#"\[(?:Q|CHECK|KEY|EX)\]"#)

    /// `text` at its line feeds, as JavaScript splits it. Swift reads "\r\n" as
    /// one character, so splitting on "\n" there finds no line break.
    static func lines(_ text: String) -> [String] {
        text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
    }

    static func isStep(_ line: String) -> Bool {
        let t = trim(line)
        guard !t.isEmpty, t.utf16.count <= 90, stepMark.matches(t) else { return false }
        if listOrTable.matches(t) || t.contains("|") { return false }
        return longWord.count(in: unitWords.replace(in: t) { _ in "" }) <= 3
    }

    /// Two steps on neighbouring lines run together in the chat's Markdown.
    private static func stepLines(_ text: String) -> String {
        guard !blockMarker.matches(text) else { return text }
        let all = lines(text)
        guard all.count > 1 else { return text }
        var out = [all[0]]
        for i in 1..<all.count {
            if isStep(all[i - 1]), isStep(all[i]) { out.append("") }
            out.append(all[i])
        }
        return out.joined(separator: "\n")
    }

    // MARK: - A line still being written

    private static let openBrace = Pattern(#"\\[dtc]?(?:frac|sqrt|text[A-Za-z]*|math[A-Za-z]*|ce|boxed)(?:\[[^\]]*\]?)?\s*(?:\{[^{}]*\}?\s*)?\z"#)
    private static let partialCommand = Pattern(#"[\^_]?\\[A-Za-z]*[ \t]*\z"#)
    private static let dollar = Pattern(#"(?<!\\)\$(?![0-9\s$])"#)

    /// The LaTeX in an unfinished line that is already closed, as text, and
    /// its multiplication stars as ×, which Markdown would otherwise take for
    /// emphasis ("2*3*4" → "234"). From the first span or code still open the
    /// line stays as it was typed.
    static func openLine(_ line: String) -> String {
        let marks = Marks(line)
        guard marks.has("\\") || marks.has("$") || marks.has("*") else { return line }
        let ns = line as NSString
        var cut = ns.length
        for (open, close) in [("\\(", "\\)"), ("\\[", "\\]")] {
            let last = ns.range(of: open, options: .backwards)
            guard last.location != NSNotFound else { continue }
            let rest = NSRange(location: last.location, length: ns.length - last.location)
            if ns.range(of: close, range: rest).location == NSNotFound { cut = min(cut, last.location) }
        }
        let dollars = dollar.ranges(in: line)
        if let last = dollars.last, let closing = inlineDollars.ranges(in: line).last {
            if last.location >= closing.location + closing.length { cut = min(cut, last.location) }
        } else if let first = dollars.first {
            cut = min(cut, first.location)
        }
        cut = min(cut, unbalanced(ns))
        if marks.has("`") {
            let closed = protected.ranges(in: line)
            let tick = backtick.ranges(in: line).first { tick in !closed.contains { NSLocationInRange(tick.location, $0) } }
            if let tick { cut = min(cut, tick.location) }
        }
        var head = ns.substring(to: cut)
        for pattern in [openBrace, partialCommand] {
            if let open = pattern.ranges(in: head).first {
                cut = open.location
                head = ns.substring(to: cut)
            }
        }
        let tail = mapText(ns.substring(from: cut)) { heldStar.replace(in: $0) { _ in "\\*" } }
        return mapText(head) { openStars(fromLatex($0)) } + tail
    }

    private static let backtick = Pattern("`")
    /// A star between two operands in a span that is still open: escaped, so
    /// that Markdown shows it.
    private static let heldStar = Pattern(#"(?<=[A-Za-z0-9)])\*(?=[A-Za-z0-9(]|\z)"#)

    /// "n*3*": the second star may turn once its right side comes, and then the
    /// first does too, so the first doesn't wait.
    private static let starBeforeStar = Pattern(
        #"(?<=(?:^|[\s(=+−×·÷/√])"# + operand + #")( ?)\*\1(?=[0-9]{1,12}\*(?!\*))"#)

    /// The star rules of `asciiOperator`, on a line still being written. "2*x"
    /// at its very end waits: the x may be the start of a word.
    private static func openStars(_ text: String) -> String {
        guard Marks(text).has("*") else { return text }
        func change(_ m: Pattern.Match) -> String {
            let rest = m.after(2)
            let waits = rest.utf16.count == 1 && rest.first?.isLetter == true
            return waits || m.insideEmphasis ? m[0] : " × "
        }
        var s = text
        // One star turned can show the next one's operand ends.
        for _ in 0..<3 {
            var next = starBeforeStar.replace(in: s, change)
            next = starBetween.replace(in: starAfterNumber.replace(in: next, change), change)
            if next == s { break }
            s = next
        }
        return s
    }

    /// Where the command whose braces are still open starts, or the end.
    private static func unbalanced(_ line: NSString) -> Int {
        var depth = 0
        var start = line.length
        var command = line.length
        for i in 0..<line.length {
            switch line.character(at: i) {
            case 0x5C: if depth == 0 { command = i }
            case 0x7B:
                if depth == 0 { start = min(command, i) }
                depth += 1
            case 0x7D: depth = max(0, depth - 1)
            default: break
            }
        }
        return depth > 0 ? start : line.length
    }

    // MARK: - What is never touched

    private static let protected = Pattern([
        #"```[\s\S]*?(?:```|\z)"#,
        #"~~~[\s\S]*?(?:~~~|\z)"#,
        #"``[^\n]*?``"#,
        #"`[^`\n]*`"#,
        #"\]\([^)\s]*\)"#,
        #"\[SOURCE:[^\]\n]*\]"#,
        wordStart + #"(?:https?://|www\.)[^\s<>]+"#,
        #"(?<![A-Za-z0-9_.+-])[A-Za-z0-9_.+\-]+@[A-Za-z0-9_\-]+\.[A-Za-z0-9_.\-]+"#,
        wordStart + #"[A-Za-z]:\\[^\s]*"#,
    ].joined(separator: "|"))

    /// Runs `change` over the ordinary text and leaves the protected stretches as they are.
    private static func mapText(_ text: String, leaving known: [NSRange]? = nil, _ change: (String) -> String) -> String {
        let ns = text as NSString
        let stops = known ?? protected.ranges(in: text)
        guard !stops.isEmpty else { return text.isEmpty ? text : change(text) }
        var out = ""
        var last = 0
        func ordinary(upTo end: Int) {
            let stretch = ns.substring(with: NSRange(location: last, length: end - last))
            if !stretch.isEmpty { out += change(stretch) }
        }
        for stop in stops {
            ordinary(upTo: stop.location)
            out += ns.substring(with: stop)
            last = stop.location + stop.length
        }
        ordinary(upTo: ns.length)
        return out
    }

    private static func applyRules(_ text: String, before: String) -> String {
        var s = text
        var marks = Marks(s)
        // Read again only after a rule changed the text.
        var stops: [NSRange]?
        var chemistry: Bool?
        let chemistryBefore = !before.isEmpty && isChemistry(before)
        for rule in rules where rule.starts.contains(where: marks.has) {
            let isAboutChemistry = chemistry ?? (chemistryBefore || isChemistry(s))
            chemistry = isAboutChemistry
            let kept = stops ?? protected.ranges(in: s)
            stops = kept
            let context = Context(chemistry: isAboutChemistry, before: before)
            let next = mapText(s, leaving: kept) { rule.apply($0, context) }
            guard next != s else { continue }
            s = next
            marks = Marks(s)
            stops = nil
            chemistry = nil
        }
        return s
    }

    /// One rule, and the ASCII marks it can start from: a text with none of
    /// them is as it should be, which spares most prose most of the work.
    private struct Rule: Sendable {
        let starts: [Unicode.Scalar]
        let apply: @Sendable (String, Context) -> String
    }

    private static let digits: [Unicode.Scalar] = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"]
    private static let rules: [Rule] = [
        Rule(starts: ["\\", "$", "\u{0C}", "\u{08}", "\t", "\r"]) { t, _ in fromLatex(t) },
        Rule(starts: ["<", "~"]) { t, _ in htmlScript(t) },
        Rule(starts: ["^", "+", "-"]) { t, c in asciiCharge(t, c) },
        Rule(starts: ["^"]) { t, _ in caret(t) },
        Rule(starts: ["_"]) { t, _ in asciiSubscript(t) },
        Rule(starts: digits) { t, c in asciiFormula(t, c) },
        Rule(starts: [">"]) { t, c in asciiArrow(t, c) },
        Rule(starts: digits + ["*", "=", "/", "("]) { t, _ in asciiOperator(t) },
        Rule(starts: ["-"]) { t, _ in asciiMinus(t) },
        Rule(starts: ["\n"]) { t, _ in stepLines(t) },
    ]

    /// Which ASCII characters a text holds.
    struct Marks {
        private var low: UInt64 = 0
        private var high: UInt64 = 0

        init(_ text: String) {
            for byte in text.utf8 where byte < 128 {
                if byte < 64 { low |= 1 << UInt64(byte) } else { high |= 1 << UInt64(byte - 64) }
            }
        }

        func has(_ mark: Unicode.Scalar) -> Bool {
            let value = UInt64(mark.value)
            return value < 64 ? low & (1 << value) != 0 : value < 128 && high & (1 << (value - 64)) != 0
        }
    }

    /// Longer than any reply or field; a longer text is returned as it came.
    static let maxLength = 20_000

    /// `text` with its formulas and math in the contract. `before` is text
    /// that comes ahead of it and only helps to judge it (is this chemistry?).
    static func normalize(_ text: String, before: String = "") -> String {
        guard mayNeedWork(text), text.utf16.count <= maxLength else { return text }
        var s = text
        // One formula fixed can show the text is chemistry, which settles the next.
        for _ in 0..<4 {
            let next = applyRules(s, before: before)
            if next == s { break }
            s = next
        }
        return s
    }

    /// A cheap look first: most prose holds none of the marks a rule starts from.
    static func mayNeedWork(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar {
            case "\t", "\r", "0"..."9", "\\", "$", "^", "_", "*", "<", ">", "~", "=", "+", "-", "−", "→", "≈", "⇌", "(", "\u{0C}", "\u{08}": return true
            default: return false
            }
        }
    }
}

// MARK: - Regular expressions with JavaScript's `replace(re, fn)`

/// An `NSRegularExpression` whose replacement is a closure. `NSRegularExpression`
/// is documented as thread-safe and is never changed after `init`.
struct Pattern: @unchecked Sendable {
    private let regex: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        do {
            regex = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Notation pattern doesn't compile: \(pattern)")
        }
    }

    struct Match {
        let source: NSString
        let result: NSTextCheckingResult

        subscript(_ group: Int) -> String {
            let range = result.range(at: group)
            return range.location == NSNotFound ? "" : source.substring(with: range)
        }

        /// Up to `length` UTF-16 units after the match.
        func after(_ length: Int) -> String {
            let start = result.range.location + result.range.length
            return source.substring(with: NSRange(location: start, length: min(length, source.length - start)))
        }

        func before(_ length: Int) -> String {
            let end = result.range.location
            let start = max(0, end - length)
            return source.substring(with: NSRange(location: start, length: end - start))
        }

        private static let bold = "**"
        private static let opens = Pattern(#"(?:^|[\s("'])\*(?=[^\s*])"#)
        private static let closes = Pattern(#"[^\s*]\*(?=[\s.,;:!?)"']|\z)"#)

        /// The match sits inside an open *emphasis* on its line.
        var insideEmphasis: Bool {
            let line = (NotationRules.lines(before(300)).last ?? "")
                .replacingOccurrences(of: Self.bold, with: "")
            return Self.opens.count(in: line) > Self.closes.count(in: line)
        }
    }

    private static func whole(_ text: NSString) -> NSRange { NSRange(location: 0, length: text.length) }

    func matches(_ text: String) -> Bool {
        regex.firstMatch(in: text, range: Self.whole(text as NSString)) != nil
    }

    func count(in text: String) -> Int {
        regex.numberOfMatches(in: text, range: Self.whole(text as NSString))
    }

    func ranges(in text: String) -> [NSRange] {
        regex.matches(in: text, range: Self.whole(text as NSString)).map(\.range)
    }

    func replace(in text: String, _ change: (Match) -> String) -> String {
        let ns = text as NSString
        let results = regex.matches(in: text, range: Self.whole(ns))
        guard !results.isEmpty else { return text }
        var out = ""
        var last = 0
        for result in results {
            out += ns.substring(with: NSRange(location: last, length: result.range.location - last))
            out += change(Match(source: ns, result: result))
            last = result.range.location + result.range.length
        }
        return out + ns.substring(from: last)
    }
}
