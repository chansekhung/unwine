import Foundation

/// Small, checked fixes to the engine's graphics files. Each recipe names the exact file it was made
/// for (by SHA-256) and the bytes it changes. A file with any other content is left alone, so a new
/// engine build simply runs stock until Unwine has a recipe for it. The engine's own files are never
/// changed: the fixes go into copies next to them.
enum RendererPatches {
    struct Edit: Sendable {
        let offset: Int
        let old: [UInt8]
        let new: [UInt8]
    }

    struct Recipe: Sendable {
        let path: String            // relative to the folder being copied
        let cleanSHA256: String
        let patchedSHA256: String
        let edits: [Edit]
    }

    // MARK: DXVK 3.1.1 (Sikarugir's async build)

    /// Async shaders for the game's main picture (DirectX 9). Sikarugir's DXVK 3.1.1-async builds a
    /// new shader in the background and skips that draw for a frame or two, but only for render
    /// targets bound in 5 frames in a row. Direct3D 9 swaps its back buffers on every Present, so
    /// draws into the game's main picture never qualified: each one built its shader while the whole
    /// game waited. That is the in-game freeze (the sound loops for a moment). The fix counts a
    /// binding within 4 frames as "in a row" ('addl $1; jne' becomes 'addl $4; ja'), which covers 3
    /// rotating back buffers plus the front buffer. With async shaders off the count is never read.
    private static let asyncBackBuffer32 = [Edit(offset: 0x15e89d, old: [0x01], new: [0x04]), Edit(offset: 0x15e8a2, old: [0x75], new: [0x77])]
    private static let asyncBackBuffer64 = [Edit(offset: 0x142712, old: [0x01], new: [0x04]), Edit(offset: 0x142717, old: [0x75], new: [0x77])]

    /// Shared textures the Mac cannot share. A Direct3D 9Ex or 11 game can ask for a texture that
    /// another device opens too: Romance of the Three Kingdoms XIV decodes its videos in Direct3D 9
    /// and shows them in Direct3D 11. Sharing needs VK_KHR_external_memory_win32, which KosmicKrisp
    /// lacks. DXVK sees that and makes a plain texture, but still tells the memory allocator to make
    /// a handle for it, and the allocator calls the driver's missing vkGetMemoryWin32HandleKHR: a
    /// jump to address 0 that closed the game. DXVK's own source still has this bug. The fix gives
    /// the plain texture no handle type (0x7fffffff), as every unshared texture has, in the code
    /// all three DLLs build in. The game keeps running; what it wanted to share stays black.
    /// 64-bit: 'movl $0,0x84(%rsp)' becomes 'movl $0x7fffffff,%eax; movups %xmm0,0x78(%rsp); nop'.
    /// 32-bit: 'movl $0,-0xc4(%ebp); pxor; movl $0,-0xc0(%ebp)' becomes
    /// 'movl $0x7fffffff,%eax; pxor; movq %xmm0,-0xc4(%ebp); nopl'. Both clear the same 8 bytes as before.
    private static func plainNotShared64(_ offset: Int) -> Edit {
        Edit(offset: offset, old: [0xc7, 0x84, 0x24, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00],
             new: [0xb8, 0xff, 0xff, 0xff, 0x7f, 0x0f, 0x11, 0x44, 0x24, 0x78, 0x90])
    }
    private static func plainNotShared32(_ offset: Int) -> Edit {
        Edit(offset: offset, old: [0xc7, 0x85, 0x3c, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00, 0x00, 0x66, 0x0f,
                                   0xef, 0xc0, 0xc7, 0x85, 0x40, 0xff, 0xff, 0xff, 0x00, 0x00, 0x00, 0x00],
             new: [0xb8, 0xff, 0xff, 0xff, 0x7f, 0x66, 0x0f, 0xef, 0xc0, 0x66, 0x0f, 0xd6,
                   0x85, 0x3c, 0xff, 0xff, 0xff, 0x0f, 0x1f, 0x80, 0x00, 0x00, 0x00, 0x00])
    }

    /// DXVK's Direct3D 9 layer, in both folders that carry it.
    private static let d3d9Fixes: [Recipe] = [
        Recipe(path: "wine/i386-windows/d3d9.dll",
               cleanSHA256: "7cc1b4f37f19783a3d356e4a5c47aa163b6b791ccadaee3d672d7dba44718d68",
               patchedSHA256: "d9b0855368d9a62c23e129f01db1c8bf3fddf245d969efb8578cb4a6e739399a",
               edits: asyncBackBuffer32 + [plainNotShared32(0x1ad88d)]),
        Recipe(path: "wine/x86_64-windows/d3d9.dll",
               cleanSHA256: "ab26d9ea248127922ec038c7e3ce10ca3627af923bc4c057100a9a7ab0c70ca2",
               patchedSHA256: "b537fba7faece1a6dbe53a637b1befb7bf537c4a17cbe4e9bccbd163eda3bcf8",
               edits: asyncBackBuffer64 + [plainNotShared64(0x18b836)]),
    ]

    /// DXVK's Direct3D 10/11 layer (DXVK as the game's graphics layer).
    private static let d3d11Fixes: [Recipe] = [
        Recipe(path: "wine/i386-windows/d3d11.dll",
               cleanSHA256: "2e356566e51d764b7dd97757b69c0322f0a798519dec345cf41cee60620611df",
               patchedSHA256: "0251878c84d3984ce3ab13c42d91b06e5684cc89ce535998bd0c22fd0d264231",
               edits: [plainNotShared32(0x128ccd)]),
        Recipe(path: "wine/x86_64-windows/d3d11.dll",
               cleanSHA256: "38eb97953a1f77c236dd8903de41cf0fcb9308c61e699d5216ef1438e504cfe1",
               patchedSHA256: "15a23a4e99da35695f766d364a3a6e0c9288fd458f67950dcaf0130794a97154",
               edits: [plainNotShared64(0xf36f6)]),
        Recipe(path: "wine/i386-windows/dxgi.dll",
               cleanSHA256: "6b4cfbcce7416e08be09753d464a47e2814a64397587b54dfa3243232d68f99a",
               patchedSHA256: "6d6c271b44c65dcb89fadf6116659d5298306256cea8e69501a55c3e31bd4c11",
               edits: [plainNotShared32(0x47f0d)]),
        Recipe(path: "wine/x86_64-windows/dxgi.dll",
               cleanSHA256: "660790b21c1e78dd565e96c95e02cb7a0fdee5a345243e2dcac0f2f3326ff083",
               patchedSHA256: "acc33d1badca36e43db69e25ff6e4293c64e02e7069b3796544afba7b0e41052",
               edits: [plainNotShared64(0x42c76)]),
    ]

    // MARK: DXVK 3.1.1_1 (Sikarugir's gplasync build, Template 1.0.26 and later)

    /// The same async back-buffer edits, at the same offsets: DxvkContext::updateRenderTargets did not
    /// change. This build fixed the shared-texture crash itself. It logs "Failed to create shared
    /// resource: VK_KHR_EXTERNAL_MEMORY_WIN32 not supported" and goes on with a plain texture, so it
    /// needs no plainNotShared edits (checked on 26 Nov 2026 with Direct3D 9Ex and 11 test programs,
    /// 32 and 64-bit: none closed). Its d3d11.dll and dxgi.dll stay as they ship.
    private static let d3d9FixesGPLAsync: [Recipe] = [
        Recipe(path: "wine/i386-windows/d3d9.dll",
               cleanSHA256: "f78f85f2416cedb61e81b9977a3e88c06a1949e19212a8803edb593c14631784",
               patchedSHA256: "64d83864160541603051848590b369651a547db69a377a598b839ca60efa9c13",
               edits: asyncBackBuffer32),
        Recipe(path: "wine/x86_64-windows/d3d9.dll",
               cleanSHA256: "4a7b4be87363530d33c611fac2dcdd71ee0587c4f09761208a328623e476f8f4",
               patchedSHA256: "b6c74247e0f55a50c4cebc77795f6b8718d19d45e0cffcd12867340be040b2d3",
               edits: asyncBackBuffer64),
    ]

    // MARK: DXVK 3.2.1 (Sikarugir's gplasync build, Template 1.0.31)

    /// This build still resets a render target's async count unless it was used in the immediately
    /// previous frame. Its compiler uses a shorter `inc` instruction, so the four-frame comparison
    /// lives in unused instruction padding. Both jumps return to the original reset/count paths.
    /// d9vk and dxvk3 contain identical d3d9.dll files for each architecture.
    private static let d3d9Fixes321GPLAsync: [Recipe] = [
        Recipe(path: "wine/i386-windows/d3d9.dll",
               cleanSHA256: "ec967079f588b03d2549bd8e4e65d6913d71cd5d4287f2851076c108415d0961",
               patchedSHA256: "dfc92d9ff5310db2c864fba5b4618df3abc496a0db45616ff777a5986e71b603",
               edits: [Edit(offset: 0xff714, old: hex("4139c875c7"), new: hex("ebbf909090")),
                       Edit(offset: 0xff6d5, old: hex("66662e0f1f840000000000"), new: hex("83c10439c87704eb3b9090"))]),
        Recipe(path: "wine/x86_64-windows/d3d9.dll",
               cleanSHA256: "54e6bfc0b049da78c783420af8c9dd064c9bb28e2b8459cb3cb8e5dc0bd32728",
               patchedSHA256: "a33bf5d8778cedbbb33ad88f11180ac0ba8b0c9a013b48aa89f81b26febcb2c1",
               edits: [Edit(offset: 0x106b76, old: hex("ffc139c875b4"), new: hex("e9d5b6000090")),
                       Edit(offset: 0x112250, old: int3(16), new: hex("83c10439c80f87d548ffffe91c49ffff"))]),
    ]

    // MARK: DXMT v0.80-244-g7c8dee1 (Sikarugir's Template 1.0.24)

    /// DXMT's command context builds its compute pipelines while it is being made (ClearUAV does, in
    /// its constructor), through its own `device_`, which was set only at the end of that constructor.
    /// So the pipelines went to whatever the memory held: Age of Mythology closed at start with
    /// "-[NSTaggedPointerString newComputePipelineStateWithDescriptor:...]: unrecognized selector".
    /// DXMT fixed it on 30 Sep 2026 (3Shain/dxmt fb4515681d), 3 commits after this build. The fix sets
    /// `device_` first: the constructor jumps to two short stops in the int3 padding between functions,
    /// which store the device and do the instructions the jump replaced, then jumps back.
    /// 32-bit: device_ is this+0xa598, the device is at 0xc(%ebp) and 0x10(%ebp), this is %edi.
    /// 64-bit: device_ is this+0xc6a0, the device is %r8, this is %rcx. _d3d12.dll builds in the same code.
    private static let deviceFirst32 = [
        Edit(offset: 0xe2994, old: hex("8b5d0c8b7510"), new: hex("e979f0f1ff90")),
        Edit(offset: 0x1a12, old: int3(14), new: hex("8b5d0c899f98a50000e942020000")),
        Edit(offset: 0x1c62, old: int3(14), new: hex("8b751089b79ca50000e92a0d0e00")),
    ]

    private static let dxmtFixes: [Recipe] = [
        Recipe(path: "wine/i386-windows/d3d11.dll",
               cleanSHA256: "bc73ae05ff336c2d40bb7d4783aa79632f974140445aaebbc07ea49871d932aa",
               patchedSHA256: "4655f60811c4c0a30302330eb56143007db138fe7e5aa754fbf08dc0669cce88",
               edits: deviceFirst32),
        Recipe(path: "wine/x86_64-windows/d3d11.dll",
               cleanSHA256: "90bf11b791af80da3936fd02870331d397a9efd70f2c0b2172eb83e7c5a81185",
               patchedSHA256: "0836f34cb225f66a9bc1fbd6e16351c15f9e75f3952c5e98a54e5d0d52d65a71",
               edits: [Edit(offset: 0xf6027, old: hex("4c8949084c8d7110"), new: hex("e956b4f0ff909090")),
                       Edit(offset: 0x1482, old: int3(12), new: hex("4c8981a0c60000e944080000")),
                       Edit(offset: 0x1cd2, old: int3(13), new: hex("4c8949084c8d7110e950430f00"))]),
        Recipe(path: "wine/x86_64-windows/_d3d12.dll",
               cleanSHA256: "4bb4d0340feac706a005d44dae06bdb801bca13436892b4b02d488c2d6b750a9",
               patchedSHA256: "456f84142ce1f33aa94ae81392cfcd8b4ec51cbef56dba7514557eee0538c374",
               edits: [Edit(offset: 0xba377, old: hex("4c8949084c8d7110"), new: hex("e90671f4ff909090")),
                       Edit(offset: 0x1482, old: int3(12), new: hex("4c8981a0c60000e9940e0000")),
                       Edit(offset: 0x2322, old: int3(13), new: hex("4c8949084c8d7110e950800b00"))]),
    ]

    private static func hex(_ s: String) -> [UInt8] {
        stride(from: 0, to: s.count, by: 2).map { UInt8(s.dropFirst($0).prefix(2), radix: 16)! }
    }
    private static func int3(_ count: Int) -> [UInt8] { [UInt8](repeating: 0xcc, count: count) }

    /// DXMT builds from 30 Sep 2026 on (v0.80-247 and later) have the fix in their own source.
    static func dxmtFixedUpstream(engine: InstalledEngine) -> Bool {
        guard let text = try? String(contentsOf: engine.rendererRoot.appendingPathComponent("dxmt/version"), encoding: .utf8),
              let m = text.firstMatch(of: #/v(\d+)\.(\d+)(?:-(\d+)-g)?/#),
              let major = Int(m.1), let minor = Int(m.2) else { return false }
        let commits = m.3.flatMap { Int($0) } ?? 0
        return (major, minor) > (0, 80) || ((major, minor) == (0, 80) && commits >= 247)
    }

    /// DXMT's wine folder games should load: Unwine's fixed copy when ready, else the engine's own.
    static func dxmt(engine: InstalledEngine) -> URL {
        fixedDir("dxmt", engine: engine) ?? engine.renderer("dxmt")
    }

    /// The renderer folders Unwine makes fixed copies of, and for each folder the fixes of every build
    /// Unwine knows: a copy gets the set whose files are the engine's own.
    static let fixedRenderers = ["d9vk", "dxvk3", "dxmt"]
    private static func recipeSets(for name: String) -> [[Recipe]] {
        switch name {
        case "dxvk3": return [d3d9Fixes + d3d11Fixes, d3d9FixesGPLAsync, d3d9Fixes321GPLAsync]
        case "dxmt": return [dxmtFixes]
        default: return [d3d9Fixes, d3d9FixesGPLAsync, d3d9Fixes321GPLAsync]
        }
    }

    /// renderer/<name>-unwine/wine when its fixed copy is ready, else nil (the game uses stock files).
    static func fixedDir(_ name: String, engine: InstalledEngine) -> URL? {
        let copy = engine.rendererRoot.appendingPathComponent("\(name)-unwine", isDirectory: true)
        guard let made = try? String(contentsOf: copy.appendingPathComponent(markerName), encoding: .utf8),
              recipeSets(for: name).contains(where: { marker($0) == made }) else { return nil }
        return copy.appendingPathComponent("wine", isDirectory: true)
    }

    // MARK: DEP for 32-bit games, decided by the game's .exe

    /// Wine turns DEP off for a whole 32-bit game as soon as it loads any DLL built without the
    /// NX_COMPAT flag. Windows decides from the game's .exe only. With DEP off, Wine marks every
    /// readable page executable, and DXMT then waits up to a second at a time for macOS to hand back
    /// a frame to draw into: Age of Mythology froze about 100 times a minute until DEP stayed on.
    /// The fix does what Windows does: a DLL without the flag no longer turns DEP off; a .exe without
    /// it still does, so old games that need it keep working. The check moves into padding at the end
    /// of the code ('testb $1,0x5f(%edi); jne' becomes a jump there, which also compares the module
    /// with the .exe's base address). This recipe patches the Steam Play runner's ntdll after the
    /// Steam bridge recipe; `exeDecidesDEPEngine` makes the same change in a copy of the engine's
    /// 32-bit folder, for Online mode and games outside Steam.
    /// Both Wine revisions moved the code and its nearby padding together, so the replacement
    /// bytes are identical; only the offsets and exact input/output hashes differ.
    private static func exeDecidesDEPEdits(site: Int, cave: Int) -> [Edit] {
        [
            Edit(offset: site, old: [0xf6, 0x47, 0x5f, 0x01, 0x75, 0x41],
                 new: [0xe9, 0x53, 0x38, 0x03, 0x00, 0x90]),
            Edit(offset: cave, old: [UInt8](repeating: 0xcc, count: 30),
                 new: [0xf6, 0x47, 0x5f, 0x01, 0x75, 0x13, 0x64, 0xa1, 0x30, 0x00, 0x00, 0x00, 0x8b, 0x40, 0x08,
                       0x3b, 0x46, 0x18, 0x75, 0x05, 0xe9, 0x95, 0xc7, 0xfc, 0xff, 0xe9, 0xd1, 0xc7, 0xfc, 0xff]),
        ]
    }

    static let exeDecidesDEP = Recipe(
        path: "i386-windows/ntdll.dll",
        cleanSHA256: "2b4b4beb0c2c2db3507ae72869b2b2f3573c6998639c1516e5d6022afc01e6c9",
        patchedSHA256: "6841711c24e16af6d1d317ce65bc74ac00e92fc0a5e6dda159c70aca9c75f231",
        edits: exeDecidesDEPEdits(site: 0x2f2ad, cave: 0x62b05))

    static let exeDecidesDEPRevision2 = Recipe(
        path: "i386-windows/ntdll.dll",
        cleanSHA256: "caea335c80bcf0ab56a367bcff316135c91ef8f524320701e6ad7b7adcf0794e",
        patchedSHA256: "169cf4a1736756c4240daa7e0cbb84ce4215f913b3a1c6ba4a4b7dc19051bac6",
        edits: exeDecidesDEPEdits(site: 0x2f26d, cave: 0x62ac5))

    static let exeDecidesDEPRunners = [exeDecidesDEP, exeDecidesDEPRevision2]

    /// Patches the runner's 32-bit ntdll in place (`wineLib` is the runner's lib/wine). A file that
    /// is already patched, or is not the build the recipe was made for, is left as it is.
    static func applyExeDecidesDEP(wineLib: URL, log: LogFile?) {
        let file = wineLib.appendingPathComponent(exeDecidesDEP.path)
        guard let sha = try? Downloader.sha256(of: file) else { return }
        if exeDecidesDEPRunners.contains(where: { $0.patchedSHA256 == sha }) { return }
        guard let recipe = exeDecidesDEPRunners.first(where: { $0.cleanSHA256 == sha }) else {
            log?.line("ntdll: not the build Unwine's DEP fix was made for, so DLLs can still turn DEP off")
            return
        }
        do {
            try apply(recipe, to: file)
            log?.line("Runner: 32-bit games keep DEP on unless their own .exe asks for it off, as on Windows")
        } catch {
            log?.line("Could not apply the DEP fix: \(error.localizedDescription)")
        }
    }

    /// The same edits on the engine's own 32-bit ntdll (no Steam bridge in it).
    static let exeDecidesDEPEngine = Recipe(
        path: "i386-windows/ntdll.dll",
        cleanSHA256: "ae3ce87f0744ea9180fc91371a2ca5a6ddb5e045e7469480b447c8cd0365c20c",
        patchedSHA256: "117ad3de04812a1d0508cb90879c85a0ca3f86eddbf814bd4ab88a4b6690aed3",
        edits: exeDecidesDEP.edits)

    static let exeDecidesDEPEngineRevision2 = Recipe(
        path: "i386-windows/ntdll.dll",
        cleanSHA256: "489aa23daa72b5096b72fffe311c7629128ed0b9a048ac1964c121f840e568af",
        patchedSHA256: "972722097c1f75b783a6ce49699eb0a7e32a8035b8402f8e923cdc813554f36e",
        edits: exeDecidesDEPRevision2.edits)

    static let exeDecidesDEPEngines = [exeDecidesDEPEngine, exeDecidesDEPEngineRevision2]

    /// wine/lib/wine-unwine/i386-windows: a clone of the engine's 32-bit Windows folder with that fix.
    private static func windowsCopy(engine: InstalledEngine) -> URL {
        engine.wineDir.appendingPathComponent("lib/wine-unwine/i386-windows", isDirectory: true)
    }

    /// The folder Unwine's own Wine bundles (Online mode, games outside Steam) should load this
    /// arch's Windows files from: the fixed 32-bit copy when it is ready, else the engine's own.
    static func windowsDir(_ arch: String, engine: InstalledEngine) -> URL {
        let own = engine.wineDir.appendingPathComponent("lib/wine/\(arch)", isDirectory: true)
        guard arch == "i386-windows" else { return own }
        let copy = windowsCopy(engine: engine)
        guard let made = try? String(contentsOf: copy.appendingPathComponent(markerName), encoding: .utf8),
              exeDecidesDEPEngines.contains(where: { marker([$0]) == made }) else { return own }
        return copy
    }

    private static func prepareWindowsCopy(engine: InstalledEngine, log: LogFile) {
        let fm = FileManager.default
        let source = engine.wineDir.appendingPathComponent("lib/wine/i386-windows", isDirectory: true)
        let copy = windowsCopy(engine: engine)
        guard fm.fileExists(atPath: source.path) else { return }
        let sha = try? Downloader.sha256(of: source.appendingPathComponent("ntdll.dll"))
        guard let recipe = exeDecidesDEPEngines.first(where: { $0.cleanSHA256 == sha }) else {
            log.line("i386-windows: not the ntdll build Unwine's DEP fix was made for, so Online mode and games outside Steam use it unchanged")
            return
        }
        let stage = copy.deletingLastPathComponent().appendingPathComponent(".i386-windows-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try clone(source, to: stage)
            try apply(recipe, to: stage.appendingPathComponent("ntdll.dll"))
            try marker([recipe]).write(to: stage.appendingPathComponent(markerName), atomically: true, encoding: .utf8)
            try? fm.removeItem(at: copy)
            try fm.moveItem(at: stage, to: copy)
            log.line("Made wine-unwine/i386-windows: in Online mode and games outside Steam, only a 32-bit game's .exe can turn DEP off")
        } catch {
            try? fm.removeItem(at: stage)
            log.line("Could not make wine-unwine/i386-windows: \(error.localizedDescription)")
        }
    }

    // MARK: Vulkan memory budget (KosmicKrisp under Rosetta)

    /// Mesa counts free memory as pages × PAGE_SIZE. Under Rosetta PAGE_SIZE is 4 KiB, but macOS counts
    /// 16 KiB pages, so KosmicKrisp reported a quarter of the real free memory (about 1.3 GiB of 18).
    /// DXVK then treated normal play as memory pressure: it kept freeing and moving memory. The fix
    /// multiplies by 16 KiB ('imulq (%rcx),%rdx' becomes 'shlq $14,%rdx'). Every Apple chip uses 16 KiB.
    /// Mesa 26.3 (Template 1.0.24), then Mesa 27.0 (Template 1.0.26 and later), where
    /// os_get_available_system_memory has the same code at another place.
    static let vulkanBudgets = [
        Recipe(path: vulkanDriverFile,
               cleanSHA256: "34e50544998477671ba2ee5a288ebd0855128b0da92e671370abeadc505dbfe3",
               patchedSHA256: "70b24b82d244e6c127f5df65ef38469ba8ffaaae25a7707a6c57a39e6f85a259",
               edits: [Edit(offset: 0x2b3a6c, old: [0x48, 0x0f, 0xaf, 0x11], new: [0x48, 0xc1, 0xe2, 0x0e])]),
        Recipe(path: vulkanDriverFile,
               cleanSHA256: "85a6525637778fc9d3c9eb20fbdb2cddb45cad09b5e719ef97c263dae7a1ef5b",
               patchedSHA256: "bb7c33271ae2098164413d531acf695fc7df35bed7592e7128b5dea5ff8517ac",
               edits: [Edit(offset: 0x2a97cc, old: [0x48, 0x0f, 0xaf, 0x11], new: [0x48, 0xc1, 0xe2, 0x0e])]),
    ]
    static let vulkanDriverFile = "libvulkan_kosmickrisp.dylib"

    /// Template 1.0.31 calls host_page_size before converting Mach page counts to bytes. Recognize
    /// this exact driver as already fixed; it needs no patched copy or alternate ICD.
    static let vulkanUpstreamFixedSHA256 = "7b8956e388987d2f166fb1915055e03c418f25ad48564c5b05a55964d910816e"

    private static let patchedDriver = "libvulkan_kosmickrisp-unwine.dylib"
    private static let patchedICD = "kosmickrisp_unwine_icd.json"

    /// The Vulkan driver file games should load: Unwine's fixed copy when ready, else KosmicKrisp,
    /// else MoltenVK. KosmicKrisp is a full Vulkan driver on Apple chips; MoltenVK lacks features
    /// DXVK 3 needs. KosmicKrisp is built for macOS 26 and later (its minos is 26.0), so on macOS 15
    /// to 25 it does not load at all, and MoltenVK (macOS 11 and later) is the only driver that runs.
    static func vulkanICD(engine: InstalledEngine) -> URL {
        let icd = engine.runtime.appendingPathComponent("Resources/vulkan/icd.d", isDirectory: true)
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) else {
            return icd.appendingPathComponent("MoltenVK_icd.json")
        }
        let fixed = icd.appendingPathComponent(patchedICD)
        if FileManager.default.fileExists(atPath: fixed.path),
           let made = try? String(contentsOf: engine.frameworks.appendingPathComponent(patchedDriver + ".unwine"), encoding: .utf8),
           vulkanBudgets.contains(where: { marker([$0]) == made }) {
            return fixed
        }
        let kosmic = icd.appendingPathComponent("kosmickrisp_mesa_icd.json")
        return FileManager.default.fileExists(atPath: kosmic.path) ? kosmic : icd.appendingPathComponent("MoltenVK_icd.json")
    }

    // MARK: Preparing the copies

    /// Makes the patched copies for this engine once. Cheap when they exist. Safe to call often.
    static func prepare(engine: InstalledEngine, log: LogFile) {
        for name in fixedRenderers where fixedDir(name, engine: engine) == nil {
            if name == "dxmt" && dxmtFixedUpstream(engine: engine) { continue }     // nothing to fix
            prepareCopy(of: engine.rendererRoot.appendingPathComponent(name, isDirectory: true),
                        to: engine.rendererRoot.appendingPathComponent("\(name)-unwine", isDirectory: true),
                        recipeSets: recipeSets(for: name), log: log)
        }
        if windowsDir("i386-windows", engine: engine) != windowsCopy(engine: engine) { prepareWindowsCopy(engine: engine, log: log) }
        prepareDriver(engine: engine, log: log)
    }

    private static let markerName = ".unwine-patch"
    private static func marker(_ recipes: [Recipe]) -> String { recipes.map(\.patchedSHA256).joined(separator: "\n") + "\n" }

    private static func prepareCopy(of source: URL, to copy: URL, recipeSets: [[Recipe]], log: LogFile) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path) else { return }
        // Only when every file is the exact build a set was made for. Each file is read once.
        var shas: [String: String] = [:]
        func sha(_ path: String) -> String? {
            if let known = shas[path] { return known }
            let value = try? Downloader.sha256(of: source.appendingPathComponent(path))
            shas[path] = value
            return value
        }
        guard let recipes = recipeSets.first(where: { $0.allSatisfy { sha($0.path) == $0.cleanSHA256 } }) else {
            log.line("\(source.lastPathComponent): not a \(layer(source)) build Unwine's fixes were made for, so its games use it unchanged")
            return
        }
        let stage = copy.deletingLastPathComponent().appendingPathComponent(".\(copy.lastPathComponent)-\(UUID().uuidString)", isDirectory: true)
        do {
            try clone(source, to: stage)
            for r in recipes { try apply(r, to: stage.appendingPathComponent(r.path)) }
            try marker(recipes).write(to: stage.appendingPathComponent(markerName), atomically: true, encoding: .utf8)
            try? fm.removeItem(at: copy)
            try fm.moveItem(at: stage, to: copy)
            log.line("Made \(copy.lastPathComponent): " + (layer(source) == "DXMT"
                ? "DXMT sets up its device before it builds its first shaders, so a game no longer closes at start"
                : "DXVK's async shaders now also cover the game's main picture, and a texture the Mac cannot share no longer closes the game"))
        } catch {
            try? fm.removeItem(at: stage)
            log.line("Could not make \(copy.lastPathComponent): \(error.localizedDescription)")
        }
    }

    private static func layer(_ folder: URL) -> String { folder.lastPathComponent == "dxmt" ? "DXMT" : "DXVK" }

    private static func prepareDriver(engine: InstalledEngine, log: LogFile) {
        let fm = FileManager.default
        let source = engine.frameworks.appendingPathComponent(vulkanDriverFile)
        let target = engine.frameworks.appendingPathComponent(patchedDriver)
        let markerFile = engine.frameworks.appendingPathComponent(patchedDriver + ".unwine")
        let icd = engine.runtime.appendingPathComponent("Resources/vulkan/icd.d", isDirectory: true)
        let made = try? String(contentsOf: markerFile, encoding: .utf8)
        guard !vulkanBudgets.contains(where: { marker([$0]) == made }) || !fm.fileExists(atPath: icd.appendingPathComponent(patchedICD).path) else { return }
        let sha = fm.fileExists(atPath: source.path) ? try? Downloader.sha256(of: source) : nil
        if sha == vulkanUpstreamFixedSHA256 { return }
        guard let vulkanBudget = vulkanBudgets.first(where: { $0.cleanSHA256 == sha }) else {
            if fm.fileExists(atPath: source.path) { log.line("KosmicKrisp: not the build Unwine's memory fix was made for, so it runs unchanged") }
            return
        }
        let stage = engine.frameworks.appendingPathComponent(".\(patchedDriver)-\(UUID().uuidString)")
        do {
            try clone(source, to: stage)
            try apply(vulkanBudget, to: stage)
            try? fm.removeItem(at: target)
            try fm.moveItem(at: stage, to: target)
            // Same folder and same relative path as the stock driver file, so it finds the same libraries.
            let json = """
            {
                "ICD": {
                    "api_version": "1.4.363",
                    "library_path": "../../../Frameworks/\(patchedDriver)"
                },
                "file_format_version": "1.0.1"
            }

            """
            if let stock = try? Data(contentsOf: icd.appendingPathComponent("kosmickrisp_mesa_icd.json")),
               let text = String(data: stock, encoding: .utf8), text.contains("libvulkan_kosmickrisp.dylib") {
                try text.replacingOccurrences(of: "libvulkan_kosmickrisp.dylib", with: patchedDriver)
                    .write(to: icd.appendingPathComponent(patchedICD), atomically: true, encoding: .utf8)
            } else {
                try json.write(to: icd.appendingPathComponent(patchedICD), atomically: true, encoding: .utf8)
            }
            try marker([vulkanBudget]).write(to: markerFile, atomically: true, encoding: .utf8)
            log.line("Made \(patchedDriver): Vulkan now reports the Mac's real free memory to games")
        } catch {
            try? fm.removeItem(at: stage)
            log.line("Could not make \(patchedDriver): \(error.localizedDescription)")
        }
    }

    /// An APFS clone (no extra disk space), or a plain copy elsewhere.
    private static func clone(_ source: URL, to target: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/cp")
        p.arguments = ["-c", "-R", source.path, target.path]
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: source, to: target)
        }
    }

    private enum PatchError: LocalizedError {
        case mismatch(String)
        var errorDescription: String? {
            switch self { case .mismatch(let file): return "\(file) did not match the recipe" }
        }
    }

    private static func apply(_ recipe: Recipe, to file: URL) throws {
        var data = try Data(contentsOf: file)
        for e in recipe.edits {
            guard e.offset + e.old.count <= data.count,
                  Array(data[e.offset..<(e.offset + e.old.count)]) == e.old else { throw PatchError.mismatch(file.lastPathComponent) }
            data.replaceSubrange(e.offset..<(e.offset + e.new.count), with: e.new)
        }
        try data.write(to: file, options: .atomic)
        guard (try? Downloader.sha256(of: file)) == recipe.patchedSHA256 else { throw PatchError.mismatch(file.lastPathComponent) }
    }
}
