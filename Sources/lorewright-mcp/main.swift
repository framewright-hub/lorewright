import Foundation
import LorewrightCore

// Read-only MCP server for Claude Desktop, the ChatGPT app and Codex. Inside the app bundle at
// Lorewright.app/Contents/MacOS/lorewright-mcp. `--world PATH` pins one world; otherwise the worlds opened last.
let args = CommandLine.arguments
let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "dev"
var pinned: [URL] = []
if let i = args.firstIndex(of: "--world"), i + 1 < args.count { pinned = [URL(fileURLWithPath: args[i + 1])] }
WorldMCP(version: version, worlds: { pinned.isEmpty ? WorldMCP.recentWorlds() : pinned }).run()
