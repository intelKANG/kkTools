        MainActor.assumeIsolated {
            let fm = FileManager.default
            let images = tempRoot.appendingPathComponent("testImages")
            let db = try! Database(path: tempRoot.appendingPathComponent("reg.db").path)
            let clip = ClipboardModule(database: db, imagesDir: images)
            let a = clip.createSnippet(title: "a", text: "pinned a")!
            let b = clip.createSnippet(title: "b", text: "pinned b")!
            clip.updateSnippet(id: a.id, title: "a", text: "pinned b")
            expect(clip.fetchItem(id: b.id)?.snippetTitle == "b", "editing one snippet preserves the other pinned entry")
            let c = clip.createSnippet(title: "c", text: "pinned c")!
            clip.updateSnippet(id: 99999999, title: "missing", text: "pinned c")
            expect(clip.fetchItem(id: c.id) != nil, "stale editor cannot remove another row")
            let tmp = images.appendingPathComponent(UUID().uuidString + ".png")
            try! Data([1]).write(to: tmp)
            let rec = clip.recordTextItem("test attachment")!
            try! db.execute("UPDATE clipboard_items SET image_path = ?, content_type = 'image' WHERE id = ?", params: [tmp.path,rec.id])
            try! db.executeRaw("CREATE TRIGGER fail BEFORE DELETE ON clipboard_items BEGIN SELECT RAISE(ABORT, 'stop'); END;")
            clip.deleteItem(id: rec.id)
            expect(fm.fileExists(atPath: tmp.path), "attachment retained on failed delete")
            try! Data([1]).write(to: tmp)
            clip.clearHistory()
            expect(fm.fileExists(atPath: tmp.path), "attachment retained on failed clear")
            try! db.executeRaw("DROP TRIGGER fail")
            try! Data([1]).write(to: tmp)
            clip.deleteItem(id: rec.id)
            expect(!fm.fileExists(atPath: tmp.path), "managed attachment removed after commit")
            let outside = tempRoot.appendingPathComponent("keep.png")
            try! Data([2]).write(to: outside)
            let other = clip.recordTextItem("external")!
            try! db.execute("UPDATE clipboard_items SET image_path = ? WHERE id = ?", params: [outside.path,other.id])
            clip.deleteItem(id: other.id)
            expect(fm.fileExists(atPath: outside.path), "unmanaged file preserved")
            let store = SettingsStore.shared
            let oldDir = store.customTemplatesDir
            defer { store.customTemplatesDir = oldDir }
            let folder = tempRoot.appendingPathComponent("templates")
            store.customTemplatesDir = folder.path
            let finder = FinderActionsModule()
            let sub = folder.appendingPathComponent("keep.txt")
            try! fm.createDirectory(at: sub, withIntermediateDirectories:true)
            let marker = sub.appendingPathComponent("keep")
            try! Data([1]).write(to: marker)
            finder.refreshTemplates()
            expect(!finder.templates.contains { $0.name == "keep.txt" }, "directories not offered as files")
            try? finder.deleteTemplate(named: "keep.txt")
            expect(fm.fileExists(atPath: marker.path), "directory retained on template delete")
            let saved = folder.appendingPathComponent("mine.txt")
            try! Data([3]).write(to:saved)
            _ = try? finder.createBlankTemplate(filename:"mine.txt")
            expect((try? Data(contentsOf:saved)) == Data([3]), "new template cannot overwrite old template")
            try! Data([3]).write(to:saved)
            try? finder.addCustomTemplate(from:tempRoot.appendingPathComponent("mine.txt"))
            expect((try? Data(contentsOf:saved)) == Data([3]), "failed import retains previous template")
        }
        do {
            let file = tempRoot.appendingPathComponent("capture.png")
            let first = try PreservingFile.create(at: file, numbered: true) { try Data([1]).write(to: $0) }
            let next = try PreservingFile.create(at: file, numbered: true) { try Data([2]).write(to: $0) }
            expect(first != next, "same-second save preserves both images")
            expect((try? Data(contentsOf: first)) == Data([1]), "original image unchanged")
            expect((try? Data(contentsOf: next)) == Data([2]), "second image readable")
        } catch { expect(false, "non-overwriting save failed") }
        MainActor.assumeIsolated {
            let cfg = tempRoot.appendingPathComponent("port.json")
            let mirror = tempRoot.appendingPathComponent("port-finder.json")
            let store = SettingsStore(configURL: cfg, finderMirrorURL: mirror)
            store.mcpPort = 70000
            expectEqual(store.snapshot().mcpPort, 65535, "clamped port also updates snapshot")
            let reopened = SettingsStore(configURL: cfg, finderMirrorURL: mirror)
            expectEqual(reopened.mcpPort, 65535, "clamped port survives reopening")
        }
        MainActor.assumeIsolated {
            let fm = FileManager.default
            let parent = tempRoot.appendingPathComponent("bad-settings")
            let cfg = parent.appendingPathComponent("settings.json")
            let mirror = parent.appendingPathComponent("mirror.json")
            try! fm.createDirectory(at: cfg, withIntermediateDirectories:true)
            let marker = cfg.appendingPathComponent("keep")
            try! Data([1]).write(to: marker)
            let failed = SettingsStore(configURL: cfg, finderMirrorURL: mirror)
            expect(failed.saveFailed, "unexpected settings directory reports failure")
            expect(fm.fileExists(atPath: marker.path), "unexpected directory preserved")
            let file = parent.appendingPathComponent("corrupt.json")
            let bad = Data("{broken".utf8)
            try! bad.write(to: file)
            let store = SettingsStore(configURL:file, finderMirrorURL: mirror)
            let backups = try! fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)
            expect(backups.contains { $0.pathExtension == "bak" && (try? Data(contentsOf: $0)) == bad }, "original bytes saved")
            expect(!store.saveFailed, "recovered settings saved")
        }
