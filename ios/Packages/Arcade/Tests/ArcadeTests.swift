import Foundation
import Testing
@testable import Arcade

@Suite("Arcade")
@MainActor
struct ArcadeTests {
    private func session(_ start: ArcadeGame? = nil) -> ArcadeSession { ArcadeSession(start: start, isMuted: false, playsMusic: true) }
    private func open(_ slug: String) -> [String: Any] { ["type": "open", "game": slug] }

    private func complete(_ game: ArcadeGame, run: String = "s-1", score: Int, max: Int, mode: String? = nil, firstTry: Int? = nil) -> [String: Any] {
        var body: [String: Any] = ["type": "complete", "game": game.rawValue, "run": run, "score": score, "max": max, "title": "Done"]
        body["mode"] = mode
        body["firstTry"] = firstTry
        return body
    }

    @discardableResult
    private func send(_ body: Any, to session: ArcadeSession) -> ArcadeResult? {
        ArcadeEvent(body: body).flatMap(session.receive)
    }

    @Test("The page is in the bundle, alone, and names all eight games")
    func page() throws {
        let page = try #require(ArcadePage.url)
        #expect(try FileManager.default.contentsOfDirectory(atPath: page.deletingLastPathComponent().path) == ["Mercurius-Arcade.html"])
        let html = try String(contentsOf: page, encoding: .utf8)
        for game in ArcadeGame.allCases {
            #expect(html.contains("'\(game.rawValue)'"), "\(game)")
            #expect(html.contains("['\(game.title)',"), "\(game)")
        }
        #expect(ArcadeGame.allCases.count == 8)
    }

    @Test("The page opens at a game, and nothing else counts as the page")
    func addresses() throws {
        let page = try #require(ArcadePage.url)
        let rush = try #require(ArcadePage.url(at: .tokenRush))
        #expect(rush.fragment == "token-rush" && rush.path == page.path && rush.isFileURL)
        #expect(ArcadePage.url(at: nil)?.fragment == nil)
        #expect(ArcadePage.isPage(page) && ArcadePage.isPage(rush))
        for other in ["https://example.com\(page.path)", "file:///etc/hosts", "about:blank"] {
            #expect(!ArcadePage.isPage(URL(string: other)), "\(other)")
        }
        #expect(!ArcadePage.isPage(nil))
    }

    @Test("A finished run gives one result, however often the page says so; a replay is another")
    func oneResult() throws {
        let session = session(.tokenRush)
        send(open("token-rush"), to: session)
        let first = try #require(send(complete(.tokenRush, score: 40, max: 40), to: session))
        #expect(first.game == .tokenRush && first.score.points == 40)
        #expect(send(complete(.tokenRush, score: 40, max: 40), to: session) == nil)
        send(open("token-rush"), to: session)
        #expect(send(complete(.tokenRush, score: 40, max: 40), to: session) == nil)
        #expect(send(complete(.tokenRush, run: "s-2", score: 25, max: 40), to: session) != nil)
    }

    @Test("A finish with no points still counts as a finish")
    func zero() {
        let session = session()
        send(open("battle-merc"), to: session)
        #expect(send(complete(.battleMerc, score: 0, max: 30), to: session)?.score.points == 0)
    }

    @Test("No result for a game that isn't open")
    func notOpen() {
        let session = session()
        #expect(send(complete(.biasBuster, score: 40, max: 40), to: session) == nil)
        send(open("arcade"), to: session)
        #expect(send(complete(.biasBuster, score: 40, max: 40), to: session) == nil)
        send(open("fact-detective"), to: session)
        #expect(send(complete(.biasBuster, score: 40, max: 40), to: session) == nil)
    }

    @Test("Only scores the rules can give")
    func rules() {
        func allowed(_ game: ArcadeGame, _ score: Int, _ max: Int, _ mode: String? = nil, _ firstTry: Int? = nil) -> Bool {
            game.accepts(ArcadeScore(points: score, max: max, mode: mode, firstTry: firstTry))
        }
        #expect(allowed(.catchMerc, 45, 45, "sprint", 3) && allowed(.catchMerc, 30, 45, "sprint", 0))
        #expect(allowed(.catchMerc, 30, 30, "practice", 1))
        #expect(!allowed(.catchMerc, 45, 45, "sprint", 2) && !allowed(.catchMerc, 45, 30, "practice", 3))
        #expect(!allowed(.catchMerc, 45, 45) && !allowed(.catchMerc, 50, 45, "sprint", 4))
        for game in ArcadeGame.allCases where game != .catchMerc {
            let max = [.factDetective, .ethicsAdventure, .battleMerc].contains(game) ? 30 : 40
            #expect(allowed(game, 0, max) && allowed(game, max, max), "\(game)")
            #expect(!allowed(game, max + 5, max) && !allowed(game, -5, max) && !allowed(game, 9000, 9000), "\(game)")
        }
    }

    @Test("Anything else the page posts is dropped")
    func junk() {
        let bodies: [Any] = ["complete", 7, ["type": "award", "xp": 40], open("chess"), ["type": "open"],
                             ["type": "sound", "muted": "yes", "music": true],
                             ["type": "complete", "game": "token-rush", "score": 40, "max": 40],
                             ["type": "complete", "game": "token-rush", "run": "a", "score": 1.5, "max": 40]]
        for body in bodies { #expect(ArcadeEvent(body: body) == nil, "\(body)") }
    }

    @Test("The sound choices follow the page, and a page that starts over is told them")
    func sound() {
        let session = session()
        #expect(session.startScript.contains("{muted:false,music:true}"))
        send(["type": "sound", "muted": true, "music": false], to: session)
        #expect(session.isMuted && !session.playsMusic)
        session.restart()
        #expect(session.startScript.contains("{muted:true,music:false}"))
    }

    @Test("With its own menu the page is told only where to report and the sound choices, and nothing hides that menu")
    func pageScript() {
        let session = session()
        #expect(session.menu == .page)
        #expect(session.startScript == """
            window.addEventListener('mercurius-arcade',e=>window.webkit.messageHandlers.arcade.postMessage(e.detail));
            window.arcadeStart={muted:false,music:true};

            """)
        #expect(!session.startScript.contains("app-menu"))
    }

    @Test("The page is told the student's section before it runs, and again if it starts over")
    func sections() throws {
        let session = ArcadeSession(start: .tokenRush, sections: ArcadeSections(now: ["u1_l2"], before: ["u1_l1"]),
                                    isMuted: false, playsMusic: true)
        func told() throws -> [String: [String]] {
            let line = try #require(session.startScript.split(separator: "\n").first { $0.hasPrefix("window.arcadeStart.sections=") })
            let json = line.dropFirst("window.arcadeStart.sections=".count).dropLast()
            return try JSONDecoder().decode([String: [String]].self, from: Data(json.utf8))
        }
        #expect(session.startScript.contains("window.arcadeStart={muted:false,music:true};"))
        #expect(try told() == ["now": ["u1_l2"], "before": ["u1_l1"]])
        session.restart()
        #expect(try told() == ["now": ["u1_l2"], "before": ["u1_l1"]])
        #expect(!self.session().startScript.contains("sections"))
    }

    @Test("A page that never opens anything counts as failed; one that did does not")
    func loading() {
        let silent = session()
        silent.giveUpIfStillLoading()
        #expect(silent.load == .failed)
        let fine = session()
        send(open("arcade"), to: fine)
        fine.giveUpIfStillLoading()
        #expect(fine.load == .ready)
    }
}
