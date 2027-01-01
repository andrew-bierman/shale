import Foundation
import Testing
@testable import ShaleCore

@Suite("Recent files")
struct RecentFilesTests {
    private func file(_ path: String, bookmark: String = "b") -> RecentFile {
        RecentFile(url: URL(fileURLWithPath: path), bookmark: Data(bookmark.utf8))
    }

    @Test("The eleventh file drops the oldest")
    func keepsTen() {
        var recents = RecentFiles()
        for number in 1...11 {
            recents.record(file("/notes/\(number).md"))
        }

        #expect(recents.entries.map(\.name) == (2...11).reversed().map { "\($0).md" })
    }

    @Test("Reopening a file moves it to the front without a duplicate and keeps the new bookmark")
    func reopening() {
        var recents = RecentFiles()
        recents.record(file("/notes/a.md", bookmark: "old"))
        recents.record(file("/notes/b.md"))

        recents.record(file("/notes/a.md", bookmark: "new"))

        #expect(recents.entries.map(\.name) == ["a.md", "b.md"])
        #expect(recents.entries.first?.bookmark == Data("new".utf8))
    }

    @Test("Storage folders are named as Files names them", arguments: [
        ("/x/File Provider Storage/a.md", "On This Device"),
        ("/x/Mobile Documents/com~apple~CloudDocs/a.md", "iCloud Drive"),
        ("/x/File Provider Storage/Work/a.md", "Work")
    ])
    func storageFolderNames(path: String, folder: String) {
        #expect(file(path).folder == folder)
    }

    @Test("The folder is shown only when two names match")
    func titles() {
        var recents = RecentFiles()
        recents.record(file("/work/todo.md"))
        recents.record(file("/home/todo.md"))
        recents.record(file("/home/other.md"))

        #expect(recents.entries.map { recents.title(for: $0) } == ["other.md", "todo.md — home", "todo.md — work"])
    }

    @Test("Removing an entry leaves the others, and the list survives encoding")
    func removeAndEncode() throws {
        var recents = RecentFiles()
        recents.record(file("/notes/a.md"))
        recents.record(file("/notes/b.md"))

        recents.remove(recents.entries[0].id)
        let decoded = try JSONDecoder().decode(RecentFiles.self, from: JSONEncoder().encode(recents))

        #expect(decoded == recents)
        #expect(decoded.entries.map(\.name) == ["a.md"])
    }

    @Test("Fast path name, folder, and batch titlesByID match Foundation URL semantics across root and nested paths")
    func fastComponentsAndBatchTitles() {
        var recents = RecentFiles()
        let nestedA = file("/Users/alex/Work/notes.md")
        let nestedB = file("/Users/alex/Personal/notes.md")
        let rootFile = file("/readme.md")

        #expect(nestedA.name == "notes.md")
        #expect(nestedA.folder == "Work")
        #expect(rootFile.name == URL(fileURLWithPath: "/readme.md").lastPathComponent)
        #expect(rootFile.folder == URL(fileURLWithPath: "/readme.md").deletingLastPathComponent().lastPathComponent)

        recents.record(nestedA)
        recents.record(nestedB)
        recents.record(rootFile)

        let batch = recents.titlesByID
        #expect(batch.count == 3)
        for entry in recents.entries {
            #expect(batch[entry.id] == recents.title(for: entry))
        }
        #expect(batch[nestedA.id] == "notes.md — Work")
        #expect(batch[nestedB.id] == "notes.md — Personal")
        #expect(batch[rootFile.id] == "readme.md")
    }
}
