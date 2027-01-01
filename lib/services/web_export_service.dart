import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../domain/models/branch.dart';
import '../domain/models/game.dart';
import '../domain/models/repository.dart';
import '../domain/models/snapshot.dart';
import '../persistence/repository_layout.dart';
import 'previewer_plugin_registry.dart';

class WebExportOptions {
  final String repoName;
  final String outputParentDir;
  final bool includeAllBranches; // false = selected branch only
  final String? selectedBranch;
  final bool includeAnnotations;
  final bool includeTags;
  final bool enableDownloads; // OFF by default
  final bool generateThumbnails;
  final bool initGitRepo;

  const WebExportOptions({
    required this.repoName,
    required this.outputParentDir,
    this.includeAllBranches = true,
    this.selectedBranch,
    this.includeAnnotations = true,
    this.includeTags = true,
    this.enableDownloads = false,
    this.generateThumbnails = true,
    this.initGitRepo = false,
  });
}

class WebExportResult {
  final Directory outputDir;
  final String repoName;
  final int exportedSnapshots;
  final int exportedBranches;
  final int exportedThumbnails;
  final int exportedDownloadFiles;
  final bool gitInitialized;

  const WebExportResult({
    required this.outputDir,
    required this.repoName,
    required this.exportedSnapshots,
    required this.exportedBranches,
    required this.exportedThumbnails,
    required this.exportedDownloadFiles,
    required this.gitInitialized,
  });
}

/// Generates a self-contained static web showcase ready to publish to GitHub
/// Pages, showing the evolution of game saves/ROMs across branches with
/// Lua/Dart preview thumbnails, optional annotations/tags, and optional
/// click-to-download links (disabled by default).
class WebExportService {
  final RepositoryLayout _layout;
  final PreviewerPluginRegistry _pluginRegistry;

  WebExportService({
    required this._layout,
    required this._pluginRegistry,
  });

  /// Generates a unique, URL-safe GitHub repository name such as:
  /// - `steam-elden-ring-web`
  /// - `rom-legend-of-zelda-web`
  static String suggestRepoName(Game game) {
    final prefix = switch (game.provider) {
      GameProviderType.steam => 'steam',
      GameProviderType.emulator => 'rom',
      _ => game.provider.id,
    };
    final slug = game.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final safeSlug = slug.isEmpty ? 'game' : slug;
    return '$prefix-$safeSlug-web';
  }

  Future<WebExportResult> exportStaticSite({
    required Game game,
    required GameRepository repository,
    required List<Branch> allBranches,
    required List<Snapshot> allSnapshots,
    required WebExportOptions options,
  }) async {
    final safeRepoName = options.repoName
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-');
    final outDir = Directory(p.join(options.outputParentDir, safeRepoName));
    await outDir.create(recursive: true);

    final thumbsDir = Directory(p.join(outDir.path, 'thumbnails'));
    final downloadsDir = Directory(p.join(outDir.path, 'downloads'));
    final workflowDir = Directory(p.join(outDir.path, '.github', 'workflows'));
    await workflowDir.create(recursive: true);

    // Filter branches & snapshots according to options.
    final activeBranchName = options.selectedBranch ?? repository.currentBranch;
    final exportedBranches = options.includeAllBranches
        ? allBranches
        : allBranches.where((b) => b.name == activeBranchName).toList();
    final allowedBranchNames = exportedBranches.map((b) => b.name).toSet();

    final exportedSnapshots = allSnapshots
        .where((s) =>
            !s.isOrigin &&
            (options.includeAllBranches ||
                allowedBranchNames.contains(s.branch)))
        .toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    final objectStore = _layout.objectStoreFor(repository.gameReference);

    // Copy game cover if available.
    String? coverRelPath;
    if (options.generateThumbnails &&
        game.coverImagePath != null &&
        await File(game.coverImagePath!).exists()) {
      await thumbsDir.create(recursive: true);
      final ext = p.extension(game.coverImagePath!);
      final destName = 'game_cover$ext';
      await File(game.coverImagePath!).copy(p.join(thumbsDir.path, destName));
      coverRelPath = 'thumbnails/$destName';
    }

    var exportedThumbs = 0;
    var exportedDownloads = 0;
    final snapPayloads = <Map<String, dynamic>>[];

    for (final snap in exportedSnapshots) {
      final shortId = snap.id.length >= 8 ? snap.id.substring(0, 8) : snap.id;
      String? thumbRelPath;

      if (options.generateThumbnails) {
        final preview = await _pluginRegistry.matchAndRun(
          game: game,
          snapshot: snap,
          objectStore: objectStore,
        );
        if (preview?.thumbnailPath != null &&
            await File(preview!.thumbnailPath!).exists()) {
          await thumbsDir.create(recursive: true);
          final ext = p.extension(preview.thumbnailPath!).isEmpty
              ? '.png'
              : p.extension(preview.thumbnailPath!);
          final thumbName = 'snap_$shortId$ext';
          await File(preview.thumbnailPath!)
              .copy(p.join(thumbsDir.path, thumbName));
          thumbRelPath = 'thumbnails/$thumbName';
          exportedThumbs++;
        } else {
          thumbRelPath = coverRelPath;
        }
      }

      final downloadFiles = <Map<String, String>>[];
      if (options.enableDownloads) {
        final snapDlDir = Directory(p.join(downloadsDir.path, shortId));
        await snapDlDir.create(recursive: true);
        for (final entry in snap.fileTree) {
          if (await objectStore.hasObject(entry.sha256Hash)) {
            final destPath = p.join(snapDlDir.path, entry.fileName);
            await objectStore.restoreObjectToPath(entry.sha256Hash, destPath);
            downloadFiles.add({
              'fileName': entry.fileName,
              'url': 'downloads/$shortId/${entry.fileName}',
            });
            exportedDownloads++;
          }
        }
      }

      snapPayloads.add({
        'id': snap.id,
        'shortId': shortId,
        'parentId': snap.parentId,
        'timestamp': snap.timestamp.toUtc().toIso8601String(),
        'branch': snap.branch,
        'author': snap.author,
        'message': snap.message ?? 'Snapshot $shortId',
        'isPinned': snap.isPinned,
        'fileCount': snap.fileTree.length,
        'thumbnail': thumbRelPath,
        if (options.includeTags) 'tags': snap.tags,
        if (options.includeAnnotations && snap.annotation != null)
          'annotation': {
            'operation': snap.annotation!.operationType.displayName,
            'description': snap.annotation!.description,
          },
        if (options.enableDownloads) 'downloads': downloadFiles,
      });
    }

    final dataJson = {
      'repoName': safeRepoName,
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'downloadsEnabled': options.enableDownloads,
      'game': {
        'name': game.name,
        'provider': game.provider.displayName,
        'platform': game.platform.displayName,
        'cover': coverRelPath,
      },
      'branches': exportedBranches
          .map((b) => {
                'name': b.name,
                'headSnapshotId': b.headSnapshotId,
                'description': b.description,
              })
          .toList(),
      'snapshots': snapPayloads,
    };

    await File(p.join(outDir.path, 'data.json')).writeAsString(
      const JsonEncoder.withIndent('  ').convert(dataJson),
    );
    await File(p.join(outDir.path, 'index.html')).writeAsString(_buildIndexHtml());
    await File(p.join(workflowDir.path, 'pages.yml'))
        .writeAsString(_buildPagesWorkflow());
    await File(p.join(outDir.path, 'README.md')).writeAsString(
      _buildReadme(game, safeRepoName, options.enableDownloads),
    );

    var gitInitialized = false;
    if (options.initGitRepo) {
      gitInitialized = await _tryInitGitRepo(outDir.path, game.name);
    }

    return WebExportResult(
      outputDir: outDir,
      repoName: safeRepoName,
      exportedSnapshots: exportedSnapshots.length,
      exportedBranches: exportedBranches.length,
      exportedThumbnails: exportedThumbs,
      exportedDownloadFiles: exportedDownloads,
      gitInitialized: gitInitialized,
    );
  }

  /// Attempts to publish an exported directory to GitHub using `gh` CLI.
  /// Returns a human-readable status message (never throws if `gh` is absent).
  Future<String> publishWithGitHubCli({
    required Directory exportedDir,
    required String repoName,
    bool isPublic = true,
  }) async {
    try {
      await _tryInitGitRepo(exportedDir.path, repoName);
      final res = await Process.run(
        'gh',
        [
          'repo',
          'create',
          repoName,
          isPublic ? '--public' : '--private',
          '--source=.',
          '--remote=origin',
          '--push',
        ],
        workingDirectory: exportedDir.path,
      );
      if (res.exitCode == 0) {
        return 'Published "$repoName" to GitHub. Enable GitHub Pages (GitHub Actions) in repository Settings.';
      }
      return 'GitHub CLI returned exit ${res.exitCode}: ${res.stderr.toString().trim()}';
    } catch (e) {
      return 'GitHub CLI (`gh`) not available or not authenticated: $e';
    }
  }

  Future<bool> _tryInitGitRepo(String dirPath, String gameName) async {
    try {
      final init = await Process.run('git', ['init'], workingDirectory: dirPath);
      if (init.exitCode != 0) return false;
      await Process.run('git', ['add', '.'], workingDirectory: dirPath);
      await Process.run(
        'git',
        ['commit', '-m', 'Initial File Stalker web export for $gameName'],
        workingDirectory: dirPath,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  String _buildPagesWorkflow() => '''name: Deploy File Stalker Showcase to GitHub Pages

on:
  push:
    branches: ["main"]
  workflow_dispatch:

permissions:
  contents: read
  pages: write
  id-token: write

jobs:
  deploy:
    environment:
      name: github-pages
      url: \${{ steps.deployment.outputs.page_url }}
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/configure-pages@v5
      - uses: actions/upload-pages-artifact@v3
        with:
          path: '.'
      - uses: actions/deploy-pages@v4
        id: deployment
''';

  String _buildReadme(Game game, String repoName, bool downloadsEnabled) => '''# ${game.name} — Save Evolution Showcase

Generated by **File Stalker** as a static GitHub Pages site (`$repoName`).

- Downloads enabled: `${downloadsEnabled ? 'yes' : 'no (disabled by default)'}`
- Deployed automatically via `.github/workflows/pages.yml`.

## Publish to GitHub Pages
```bash
git init
git add .
git commit -m "Publish ${game.name} save evolution"
gh repo create $repoName --public --source=. --push
```
Then open **Settings → Pages → Source: GitHub Actions** on GitHub.
''';

  String _buildIndexHtml() => '''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>File Stalker — Save Evolution</title>
  <style>
    :root {
      --bg: #0B0D12; --surface: #13161F; --elev: #1B202C;
      --border: #262C3B; --accent: #5B8CFF; --accent2: #38BDF8;
      --clean: #34D399; --pending: #FBBF24; --text: #F1F5F9; --muted: #94A3B8;
    }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: Inter, system-ui, -apple-system, sans-serif; background: var(--bg); color: var(--text); }
    header { padding: 20px 28px; background: var(--surface); border-bottom: 1px solid var(--border); display: flex; flex-wrap: wrap; gap: 14px; align-items: center; }
    header img { width: 52px; height: 72px; object-fit: cover; border-radius: 8px; border: 1px solid var(--border); }
    .controls { display: flex; gap: 10px; margin-left: auto; flex-wrap: wrap; }
    select, input { background: var(--elev); color: var(--text); border: 1px solid var(--border); border-radius: 8px; padding: 8px 12px; font-size: 13px; }
    .branch-strip { display: flex; gap: 8px; flex-wrap: wrap; padding: 12px 28px; background: var(--elev); border-bottom: 1px solid var(--border); align-items: center; }
    .bchip { cursor: pointer; display: inline-flex; align-items: center; gap: 6px; padding: 5px 10px; border-radius: 999px; font-size: 11px; font-weight: 600; border: 1px solid var(--border); background: var(--surface); color: var(--text); }
    .bchip.active { border-color: var(--accent); background: rgba(91,140,255,.16); }
    .dot { width: 8px; height: 8px; border-radius: 50%; display: inline-block; }
    main { max-width: 1180px; margin: 0 auto; padding: 20px 24px; }
    .tree { display: flex; flex-direction: column; position: relative; }
    .tree-row { display: grid; grid-template-columns: var(--graph-w, 120px) 1fr; align-items: stretch; min-height: 92px; }
    .graph-cell { position: relative; }
    .graph-cell svg { display: block; width: 100%; height: 100%; }
    .card { background: var(--surface); border: 1px solid var(--border); border-radius: 12px; overflow: hidden; display: flex; flex-direction: row; gap: 14px; margin: 6px 0; padding: 10px; align-items: center; }
    .thumb { width: 72px; height: 72px; flex-shrink: 0; border-radius: 8px; background: var(--bg); display: flex; align-items: center; justify-content: center; overflow: hidden; border: 1px solid var(--border); }
    .thumb img { width: 100%; height: 100%; object-fit: contain; }
    .body { flex: 1; display: flex; flex-direction: column; gap: 5px; min-width: 0; }
    .row { display: flex; gap: 6px; flex-wrap: wrap; align-items: center; }
    .pill { font-size: 10px; font-weight: 600; padding: 3px 7px; border-radius: 6px; border: 1px solid var(--accent); color: var(--accent); background: rgba(91,140,255,.14); }
    .pill.pin { border-color: var(--pending); color: var(--pending); background: rgba(251,191,36,.14); }
    .pill.head { border-color: var(--clean); color: var(--clean); background: rgba(52,211,153,.14); }
    .pill.tag { border-color: var(--accent2); color: var(--accent2); background: rgba(56,189,248,.12); }
    .meta { font-size: 11px; color: var(--muted); font-family: ui-monospace, monospace; }
    .dl { display: inline-block; text-decoration: none; font-size: 11px; font-weight: 600; color: var(--text); background: var(--accent); padding: 4px 9px; border-radius: 6px; }
  </style>
</head>
<body>
  <header id="header"></header>
  <div id="branchStrip" class="branch-strip"></div>
  <main>
    <div id="tree" class="tree"></div>
  </main>
  <script>
    const COLORS = ['#5B8CFF', '#34D399', '#FBBF24', '#F472B6', '#A78BFA', '#38BDF8'];
    fetch('data.json').then(r => r.json()).then(data => {
      const header = document.getElementById('header');
      const branchStrip = document.getElementById('branchStrip');
      const tree = document.getElementById('tree');

      const branchNames = ['main'];
      for (const b of data.branches) { if (!branchNames.includes(b.name)) branchNames.push(b.name); }
      for (const s of data.snapshots) { if (!branchNames.includes(s.branch)) branchNames.push(s.branch); }
      const laneOf = Object.fromEntries(branchNames.map((n, i) => [n, i]));
      const colorOf = n => COLORS[(laneOf[n] || 0) % COLORS.length];
      const headBySnap = {};
      for (const b of data.branches) {
        (headBySnap[b.headSnapshotId] = headBySnap[b.headSnapshotId] || []).push(b.name);
      }

      let selectedBranch = 'all';
      let query = '';

      header.innerHTML =
        (data.game.cover ? '<img src="' + data.game.cover + '" alt="cover" />' : '') +
        '<div><div style="font-size:20px;font-weight:700">' + data.game.name + '</div>' +
        '<div class="meta">' + data.game.provider + ' • ' + data.game.platform + ' • ' + data.branches.length + ' branches • ' + data.snapshots.length + ' snapshots</div></div>' +
        '<div class="controls">' +
        '<input id="searchBox" placeholder="Search messages or #tags..." />' +
        '</div>';

      function renderStrip() {
        const counts = {};
        for (const s of data.snapshots) counts[s.branch] = (counts[s.branch] || 0) + 1;
        branchStrip.innerHTML =
          '<button class="bchip ' + (selectedBranch === 'all' ? 'active' : '') + '" data-b="all">All branches (' + data.snapshots.length + ')</button>' +
          branchNames.map(n =>
            '<button class="bchip ' + (selectedBranch === n ? 'active' : '') + '" data-b="' + n + '">' +
            '<span class="dot" style="background:' + colorOf(n) + '"></span>' +
            n + ' (' + (counts[n] || 0) + ')</button>'
          ).join('');
        branchStrip.querySelectorAll('.bchip').forEach(btn => {
          btn.onclick = () => { selectedBranch = btn.dataset.b; renderStrip(); render(); };
        });
      }

      function render() {
        const items = data.snapshots.filter(s => {
          if (selectedBranch !== 'all' && s.branch !== selectedBranch) return false;
          if (!query) return true;
          const q = query.toLowerCase();
          return (s.message || '').toLowerCase().includes(q) ||
            (s.tags || []).some(t => ('#' + t).toLowerCase().includes(q)) ||
            (s.annotation?.description || '').toLowerCase().includes(q);
        });
        const laneW = 24;
        const graphW = Math.max(60, 28 + branchNames.length * laneW);
        tree.style.setProperty('--graph-w', graphW + 'px');
        const rowById = Object.fromEntries(items.map((s, i) => [s.id, i]));
        const byId = Object.fromEntries(items.map(s => [s.id, s]));
        const lx = lane => 20 + lane * laneW;
        const cy = 46;

        tree.innerHTML = items.map((s, idx) => {
          const lane = laneOf[s.branch] || 0;
          const col = colorOf(s.branch);
          const nx = lx(lane);
          let lines = '';

          // Pass-through vertical lines
          for (const other of items) {
            if (!other.parentId) continue;
            const cr = rowById[other.id];
            const pr = rowById[other.parentId];
            if (cr !== undefined && pr !== undefined && cr < idx && pr > idx) {
              const ox = lx(laneOf[other.branch] || 0);
              lines += '<line x1="' + ox + '" y1="0" x2="' + ox + '" y2="100" stroke="' + colorOf(other.branch) + '" stroke-width="2" stroke-opacity="0.45"/>';
            }
          }
          // Incoming curves from children above
          for (const child of items) {
            if (child.parentId === s.id) {
              const cx = lx(laneOf[child.branch] || 0);
              const cc = colorOf(child.branch);
              lines += (cx === nx)
                ? '<line x1="' + nx + '" y1="0" x2="' + nx + '" y2="' + cy + '" stroke="' + cc + '" stroke-width="2"/>'
                : '<path d="M ' + cx + ' 0 C ' + cx + ' 24, ' + nx + ' 22, ' + nx + ' ' + cy + '" fill="none" stroke="' + cc + '" stroke-width="2"/>';
            }
          }
          // Outgoing curve to parent below
          if (s.parentId && byId[s.parentId]) {
            const px = lx(laneOf[byId[s.parentId].branch] || 0);
            lines += (px === nx)
              ? '<line x1="' + nx + '" y1="' + cy + '" x2="' + nx + '" y2="100" stroke="' + col + '" stroke-width="2"/>'
              : '<path d="M ' + nx + ' ' + cy + ' C ' + nx + ' 70, ' + px + ' 70, ' + px + ' 100" fill="none" stroke="' + col + '" stroke-width="2"/>';
          }
          lines += '<circle cx="' + nx + '" cy="' + cy + '" r="6.5" fill="' + col + '"/>';
          lines += '<circle cx="' + nx + '" cy="' + cy + '" r="3" fill="#0B0D12"/>';

          const heads = headBySnap[s.id] || [];
          return '<div class="tree-row">' +
            '<div class="graph-cell"><svg viewBox="0 0 ' + graphW + ' 92" preserveAspectRatio="none">' + lines + '</svg></div>' +
            '<article class="card">' +
            (s.thumbnail ? '<div class="thumb"><img src="' + s.thumbnail + '" alt="preview" /></div>' : '') +
            '<div class="body">' +
            '<div class="row">' +
            '<span class="pill" style="border-color:' + col + ';color:' + col + '">' + s.branch + '</span>' +
            heads.map(h => '<span class="pill head">HEAD → ' + h + '</span>').join('') +
            (s.isPinned ? '<span class="pill pin">Pinned</span>' : '') +
            '<span class="meta" style="margin-left:auto">' + s.shortId + '</span>' +
            '</div>' +
            '<div style="font-weight:600;font-size:14px">' + (s.message || 'Snapshot') + '</div>' +
            (s.annotation ? '<div style="font-size:12px;color:#CBD5E1">' + s.annotation.description + '</div>' : '') +
            (s.tags && s.tags.length ? '<div class="row">' + s.tags.map(t => '<span class="pill tag">#' + t + '</span>').join('') + '</div>' : '') +
            '<div class="meta">' + new Date(s.timestamp).toLocaleString() + ' • ' + s.fileCount + ' files</div>' +
            (data.downloadsEnabled && s.downloads && s.downloads.length ?
              '<div class="row">' + s.downloads.map(d => '<a class="dl" href="' + d.url + '" download>Download ' + d.fileName + '</a>').join('') + '</div>' : '') +
            '</div></article></div>';
        }).join('');
      }

      document.getElementById('searchBox').oninput = e => { query = e.target.value; render(); };
      renderStrip();
      render();
    });
  </script>
</body>
</html>
''';
}
