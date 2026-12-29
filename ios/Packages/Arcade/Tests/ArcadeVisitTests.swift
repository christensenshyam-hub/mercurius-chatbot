import Foundation
import JavaScriptCore
import Testing
@testable import Arcade

/// A visit in the white look: the app's own menu, and one page for every game.
@Suite("Arcade visit, with the app's menu")
@MainActor
struct ArcadeVisitTests {
    private func session(_ start: ArcadeGame? = nil) -> ArcadeSession {
        ArcadeSession(start: start, menu: .native, isMuted: false, playsMusic: true)
    }

    private func finished(_ game: ArcadeGame, run: String, _ points: Int, of max: Int = 40) -> ArcadeEvent {
        .completed(ArcadeResult(id: run, game: game, score: ArcadeScore(points: points, max: max, mode: nil, firstTry: nil)))
    }

    /// At the menu, with the page loaded behind it.
    private func atMenu() -> ArcadeSession {
        let session = session()
        #expect(session.beginLoad() == nil)
        _ = session.receive(.opened(nil))
        return session
    }

    /// In a game picked on the menu.
    private func playing(_ game: ArcadeGame) -> ArcadeSession {
        let session = atMenu()
        play(game, in: session)
        return session
    }

    private func play(_ game: ArcadeGame, in session: ArcadeSession) {
        session.choose(game)
        session.landed()
        #expect(session.gameToOpen() == game)
        _ = session.receive(.opened(game))
        #expect(session.isGameOpen && session.place == .game(game))
    }

    @Test("Starts at the menu, or at a lesson's game")
    func start() {
        let menu = session()
        #expect(menu.place == .menu && menu.needsLoad && !menu.isGameOpen)
        let lesson = session(.catchMerc)
        #expect(lesson.place == .game(.catchMerc))
        #expect(lesson.beginLoad() == .catchMerc && !lesson.needsLoad)
        lesson.landed()
        // Its address already said so.
        #expect(lesson.gameToOpen() == nil && !lesson.isGameOpen)
        _ = lesson.receive(.opened(.catchMerc))
        #expect(lesson.isGameOpen && lesson.gameToOpen() == nil)
    }

    /// As much of a browser as the start script uses. `told` keeps, for each
    /// message to the app, whether the stage was hidden by then.
    private static let browser = """
        const names=new Set(),styles=[],heard=[],told=[];
        const document={createElement:()=>({}),documentElement:{append:s=>styles.push(s.textContent),
         classList:{toggle:(n,on)=>on?names.add(n):names.delete(n)}}};
        const window={addEventListener:(type,f)=>{if(type==='mercurius-arcade')heard.push(f)},
         webkit:{messageHandlers:{arcade:{postMessage:d=>told.push(d.type+' '+names.has('app-menu'))}}}};
        const say=detail=>heard.forEach(f=>f({detail}));
        """

    @Test("The page's menu is hidden before the app is told of it, and only its menu")
    func script() throws {
        let page = try #require(JSContext())
        page.evaluateScript(Self.browser)
        page.evaluateScript(session().startScript)
        #expect(page.exception == nil, "\(String(describing: page.exception))")
        func isHidden(_ message: String) -> Bool {
            page.evaluateScript("say(\(message))")
            return page.evaluateScript("names.has('app-menu')").toBool()
        }
        #expect(isHidden("{type:'open',game:'arcade'}"))
        #expect(isHidden("{type:'sound',muted:true,music:true}"))
        #expect(!isHidden("{type:'open',game:'token-rush'}"))
        #expect(!isHidden("{type:'pause',game:'token-rush'}"))
        #expect(!isHidden("{type:'complete',game:'token-rush'}"))
        #expect(isHidden("{type:'open',game:'arcade'}"))
        #expect(page.evaluateScript("told.join()").toString()
            == "open true,sound true,open false,pause false,complete false,open true")
        let style = try #require(page.evaluateScript("styles.join()").toString())
        #expect(style.contains("html,body{background:transparent!important}") && style.contains("html.app-menu main{visibility:hidden}"))
        #expect(style.contains("#live{bottom:0}"), "VoiceOver's line is outside the frame")
        #expect(page.exception == nil)
    }

    @Test("Otherwise the page is told the same as with its own menu")
    func sameScript() {
        let pages = ArcadeSession(start: nil, isMuted: false, playsMusic: true).startScript
        #expect(session().startScript.hasSuffix(pages) && session().startScript != pages)
    }

    @Test("The first load opens the page's menu, out of sight, and moves nobody")
    func hiddenFirstLoad() {
        #expect(atMenu().place == .menu)
        let early = session()
        #expect(early.beginLoad() == nil)
        early.choose(.tokenRush)
        _ = early.receive(.opened(nil))
        #expect(early.place == .game(.tokenRush) && !early.isGameOpen)
    }

    @Test("A pick opens once, when its picture has landed")
    func opensOnce() {
        let session = atMenu()
        session.choose(.biasBuster)
        #expect(session.place == .game(.biasBuster))
        #expect(session.gameToOpen() == nil)
        session.landed()
        #expect(session.gameToOpen() == .biasBuster)
        #expect(session.gameToOpen() == nil && !session.isGameOpen)
        _ = session.receive(.opened(.biasBuster))
        #expect(session.isGameOpen && session.gameToOpen() == nil)
    }

    @Test("A pick before the page is ready opens once it is")
    func slowPage() {
        let session = session()
        #expect(session.beginLoad() == nil)
        session.choose(.factDetective)
        session.landed()
        #expect(session.gameToOpen() == nil)
        _ = session.receive(.opened(nil))
        #expect(session.gameToOpen() == .factDetective)
        #expect(session.gameToOpen() == nil)
    }

    @Test("Back to arcade leads to the menu, once, and any game can be next")
    func wayBack() {
        let session = playing(.tokenRush)
        _ = session.receive(.opened(nil))
        #expect(session.place == .menu && !session.isGameOpen)
        session.landed()
        #expect(session.gameToOpen() == nil)
        session.choose(.battleMerc)
        // The page says it again: the student has already picked.
        _ = session.receive(.opened(nil))
        #expect(session.place == .game(.battleMerc))
        // The last game's picture had landed; this one's hasn't.
        #expect(session.gameToOpen() == nil)
        session.landed()
        #expect(session.gameToOpen() == .battleMerc)
        _ = session.receive(.opened(.battleMerc))
        _ = session.receive(.opened(nil))
        play(.battleMerc, in: session)
    }

    @Test("A lesson's game leads back to the menu too")
    func wayBackFromALesson() {
        let session = session(.catchMerc)
        _ = session.beginLoad()
        _ = session.receive(.opened(.catchMerc))
        _ = session.receive(.opened(nil))
        #expect(session.place == .menu)
        play(.catchMerc, in: session)
    }

    @Test("Only the student's own game counts as open")
    func anotherGame() {
        let session = atMenu()
        session.choose(.tokenRush)
        _ = session.receive(.opened(.biasBuster))
        #expect(!session.isGameOpen)
    }

    @Test("Inside a game there is no picking another")
    func noPickInAGame() {
        let session = playing(.tokenRush)
        session.choose(.biasBuster)
        #expect(session.place == .game(.tokenRush) && session.isGameOpen)
    }

    @Test("A page that starts over comes back at the student's game, or waits at the menu")
    func restarts() {
        let inGame = playing(.privacyPatrol)
        inGame.restart()
        #expect(inGame.needsLoad && !inGame.isGameOpen && inGame.place == .game(.privacyPatrol))
        #expect(inGame.beginLoad() == .privacyPatrol)
        #expect(inGame.gameToOpen() == nil)
        _ = inGame.receive(.opened(.privacyPatrol))
        #expect(inGame.isGameOpen && inGame.gameToOpen() == nil)

        let menu = atMenu()
        menu.restart()
        #expect(menu.needsLoad && menu.place == .menu)
        menu.choose(.ethicsAdventure)
        menu.landed()
        #expect(menu.needsLoad)
        #expect(menu.beginLoad() == .ethicsAdventure && !menu.needsLoad)

        let untouched = atMenu()
        untouched.restart()
        #expect(untouched.beginLoad() == nil)
    }

    @Test("After a failure the next pick loads the page again, at that game")
    func failure() {
        let session = session()
        #expect(session.beginLoad() == nil)
        session.giveUpIfStillLoading()
        #expect(session.load == .failed && session.place == .menu && !session.needsLoad)
        session.choose(.promptBuilder)
        #expect(session.load == .loading && session.needsLoad)
        #expect(session.beginLoad() == .promptBuilder)
        _ = session.receive(.opened(.promptBuilder))
        #expect(session.isGameOpen)
    }

    @Test("The best XP of the visit: 0 counts, a lower score doesn't replace it, a refused one never shows")
    func best() {
        let session = playing(.tokenRush)
        #expect(session.best.isEmpty)
        #expect(session.receive(finished(.tokenRush, run: "a", 0)) != nil)
        #expect(session.best == [.tokenRush: 0])
        _ = session.receive(finished(.tokenRush, run: "b", 30))
        _ = session.receive(finished(.tokenRush, run: "c", 10))
        #expect(session.best == [.tokenRush: 30])
        // More than the rules give, a run told twice, and a game that isn't open.
        #expect(session.receive(finished(.tokenRush, run: "d", 45)) == nil)
        #expect(session.receive(finished(.tokenRush, run: "b", 40)) == nil)
        #expect(session.receive(finished(.biasBuster, run: "e", 40)) == nil)
        #expect(session.best == [.tokenRush: 30])
        session.restart()
        #expect(session.best == [.tokenRush: 30])
    }

    @Test("At the menu no result counts")
    func resultAtTheMenu() {
        let session = playing(.tokenRush)
        _ = session.receive(.opened(nil))
        #expect(session.receive(finished(.tokenRush, run: "a", 40)) == nil)
        #expect(session.best.isEmpty)
    }

    @Test("With the page's own menu a visit has no pick, and loads where it started")
    func pageMenu() {
        let session = ArcadeSession(start: .tokenRush, isMuted: false, playsMusic: true)
        _ = session.receive(.opened(.tokenRush))
        _ = session.receive(.opened(.biasBuster))
        session.choose(.catchMerc)
        session.landed()
        #expect(session.gameToOpen() == nil)
        _ = session.receive(.opened(nil))
        session.restart()
        #expect(session.beginLoad() == .tokenRush)
    }
}
