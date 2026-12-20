import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/models/file_model.dart';
import 'package:flutter_hbb/utils/android_documents.dart';

/// Visual styling for a file/folder/drive entry in NeoDesk v9 file manager.
class NeoFileTypeStyle {
  final IconData icon;
  final Color color;
  final Color bgColor;
  final String categoryLabel;

  const NeoFileTypeStyle({
    required this.icon,
    required this.color,
    required this.bgColor,
    required this.categoryLabel,
  });

  static const _imageExts = {
    'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif', 'svg', 'ico',
    'tiff', 'tif', 'raw', 'dng',
  };
  static const _videoExts = {
    'mp4', 'mov', 'mkv', 'avi', 'webm', 'flv', 'wmv', 'm4v', '3gp', 'ts',
  };
  static const _audioExts = {
    'mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg', 'wma', 'opus', 'amr',
  };
  static const _docExts = {
    'doc', 'docx', 'txt', 'md', 'rtf', 'pages', 'odt', 'log',
  };
  static const _sheetExts = {'xls', 'xlsx', 'csv', 'tsv', 'numbers', 'ods'};
  static const _slideExts = {'ppt', 'pptx', 'key', 'odp'};
  static const _archiveExts = {
    'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'tgz', 'iso',
  };
  static const _installerExts = {
    'apk', 'aab', 'exe', 'msi', 'dmg', 'pkg', 'deb', 'rpm', 'appimage',
  };
  static const _codeExts = {
    'dart', 'rs', 'py', 'js', 'ts', 'tsx', 'jsx', 'json', 'yaml', 'yml', 'toml',
    'xml', 'html', 'css', 'scss', 'sh', 'bash', 'zsh', 'ps1', 'bat', 'c', 'cpp',
    'h', 'hpp', 'java', 'kt', 'swift', 'go', 'sql', 'ini', 'conf', 'env',
  };

  static NeoFileTypeStyle forEntry(Entry entry) {
    if (entry.isDrive) {
      return const NeoFileTypeStyle(
        icon: Icons.storage_rounded,
        color: NeoGlassColors.accent,
        bgColor: NeoGlassColors.accentSoft,
        categoryLabel: '本地磁盘',
      );
    }
    if (entry.isDirectory) {
      return const NeoFileTypeStyle(
        icon: Icons.folder_rounded,
        color: Color(0xFFE59500),
        bgColor: Color(0xFFFFF4DC),
        categoryLabel: '文件夹',
      );
    }
    return forFileName(entry.name);
  }

  static NeoFileTypeStyle forFileName(String name) {
    final dot = name.lastIndexOf('.');
    final ext = (dot > 0 && dot < name.length - 1)
        ? name.substring(dot + 1).toLowerCase()
        : '';
    if (_imageExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.image_rounded,
        color: Color(0xFF10B981),
        bgColor: Color(0xFFE8FBF3),
        categoryLabel: '图片',
      );
    }
    if (_videoExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.play_circle_fill_rounded,
        color: Color(0xFFF97316),
        bgColor: Color(0xFFFFF1E6),
        categoryLabel: '视频',
      );
    }
    if (_audioExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.music_note_rounded,
        color: Color(0xFF8B5CF6),
        bgColor: Color(0xFFF3EEFF),
        categoryLabel: '音频',
      );
    }
    if (ext == 'pdf') {
      return const NeoFileTypeStyle(
        icon: Icons.picture_as_pdf_rounded,
        color: Color(0xFFEF4444),
        bgColor: Color(0xFFFEEEEE),
        categoryLabel: 'PDF',
      );
    }
    if (_docExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.description_rounded,
        color: NeoGlassColors.accent,
        bgColor: NeoGlassColors.accentSoft,
        categoryLabel: '文档',
      );
    }
    if (_sheetExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.table_chart_rounded,
        color: Color(0xFF16A34A),
        bgColor: Color(0xFFEAF9EF),
        categoryLabel: '表格',
      );
    }
    if (_slideExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.slideshow_rounded,
        color: Color(0xFFEA580C),
        bgColor: Color(0xFFFFEFE6),
        categoryLabel: '演示文稿',
      );
    }
    if (_archiveExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.folder_zip_rounded,
        color: Color(0xFFB45309),
        bgColor: Color(0xFFFEF3E2),
        categoryLabel: '压缩包',
      );
    }
    if (_installerExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.inventory_2_rounded,
        color: Color(0xFF4F46E5),
        bgColor: Color(0xFFEEF0FF),
        categoryLabel: '安装包',
      );
    }
    if (_codeExts.contains(ext)) {
      return const NeoFileTypeStyle(
        icon: Icons.code_rounded,
        color: Color(0xFF0891B2),
        bgColor: Color(0xFFE6F8FC),
        categoryLabel: '代码/配置',
      );
    }
    return const NeoFileTypeStyle(
      icon: Icons.insert_drive_file_rounded,
      color: Color(0xFF64748B),
      bgColor: Color(0xFFF1F3F6),
      categoryLabel: '文件',
    );
  }
}

/// Pure, unit-testable helpers for NeoDesk file transfer UX.
class NeoFileTransferHelper {
  NeoFileTransferHelper._();

  /// Returns true when [target] can directly receive uploaded/downloaded files.
  /// Windows drive listing ('/') cannot accept files until a drive is opened.
  static bool canWriteToTarget(DirectoryData target) {
    final p = target.directory.path.trim();
    if (p.isEmpty) return false;
    if (target.options.isWindows && p == '/') return false;
    return true;
  }

  /// Human-friendly display path for local or remote directories.
  static String friendlyPath(
    String path, {
    String homePath = '',
    bool isAndroidLocal = false,
    bool isWindows = false,
  }) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return '正在加载…';
    if (isWindows && trimmed == '/') return '此电脑';
    if (AndroidDocuments.isPath(trimmed)) {
      return AndroidDocuments.displayPath(trimmed);
    }
    if (isAndroidLocal && homePath.isNotEmpty) {
      final normHome = PathUtil.posixContext.normalize(homePath);
      final normPath = PathUtil.posixContext.normalize(trimmed);
      if (normPath == normHome) return 'NeoDesk 存储';
      if (PathUtil.posixContext.isWithin(normHome, normPath)) {
        final rel = PathUtil.posixContext.relative(normPath, from: normHome);
        return 'NeoDesk 存储/$rel';
      }
    }
    return trimmed;
  }

  /// Compact 1-segment destination label for the destination banner.
  static String shortFolderName(
    String path, {
    String homePath = '',
    bool isAndroidLocal = false,
    bool isWindows = false,
  }) {
    final friendly = friendlyPath(
      path,
      homePath: homePath,
      isAndroidLocal: isAndroidLocal,
      isWindows: isWindows,
    );
    if (friendly == '正在加载…' ||
        friendly == '此电脑' ||
        friendly == 'NeoDesk 存储' ||
        friendly == '/') {
      return friendly;
    }
    final cleaned = friendly.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');
    final idx = cleaned.lastIndexOf('/');
    if (idx < 0 || idx == cleaned.length - 1) return cleaned;
    return cleaned.substring(idx + 1);
  }

  /// Compact human-readable modified timestamp.
  static String formatModifiedTime(int epochSeconds, {DateTime? now}) {
    if (epochSeconds <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    final date = DateTime(dt.year, dt.month, dt.day);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final diffDays = today.difference(date).inDays;
    if (diffDays == 0) return '今天 $hh:$mm';
    if (diffDays == 1) return '昨天 $hh:$mm';
    final mo = dt.month.toString().padLeft(2, '0');
    final da = dt.day.toString().padLeft(2, '0');
    if (dt.year == ref.year) return '$mo-$da $hh:$mm';
    return '${dt.year}-$mo-$da';
  }

  /// Deduplicates filenames within a single multi-file staging batch.
  static String uniqueStagingName(String rawName, Set<String> usedNames) {
    final cleaned = rawName.trim().isEmpty ? 'file' : rawName.trim();
    if (usedNames.add(cleaned)) return cleaned;
    final dot = cleaned.lastIndexOf('.');
    final stem = dot > 0 ? cleaned.substring(0, dot) : cleaned;
    final ext = dot > 0 ? cleaned.substring(dot) : '';
    var i = 1;
    while (true) {
      final candidate = '$stem ($i)$ext';
      if (usedNames.add(candidate)) return candidate;
      i++;
    }
  }

  /// Filters entries by case-insensitive substring query.
  static List<Entry> filterEntries(List<Entry> entries, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return entries;
    return entries
        .where((e) => e.name.toLowerCase().contains(q))
        .toList(growable: false);
  }
}

/// Snapshot summary of [JobController.jobTable] for badges and banners.
class NeoTransferSummary {
  final int activeCount;
  final int pausedCount;
  final int doneCount;
  final int errorCount;
  final int totalCount;
  final JobProgress? currentJob;

  const NeoTransferSummary({
    required this.activeCount,
    required this.pausedCount,
    required this.doneCount,
    required this.errorCount,
    required this.totalCount,
    required this.currentJob,
  });

  factory NeoTransferSummary.fromJobs(List<JobProgress> jobs) {
    var active = 0;
    var paused = 0;
    var done = 0;
    var error = 0;
    JobProgress? firstActive;
    JobProgress? lastError;

    for (final job in jobs) {
      switch (job.state) {
        case JobState.inProgress:
        case JobState.none:
          active++;
          firstActive ??= job;
          break;
        case JobState.paused:
          paused++;
          break;
        case JobState.done:
          done++;
          break;
        case JobState.error:
          error++;
          lastError = job;
          break;
      }
    }

    final current = firstActive ??
        lastError ??
        (jobs.isNotEmpty ? jobs.last : null);
    return NeoTransferSummary(
      activeCount: active,
      pausedCount: paused,
      doneCount: done,
      errorCount: error,
      totalCount: jobs.length,
      currentJob: current,
    );
  }

  bool get hasJobs => totalCount > 0;
  bool get isTransferring => activeCount > 0;
}

/// Soft rounded colorful file-type icon tile.
class NeoFileIconBadge extends StatelessWidget {
  final Entry entry;
  final double size;

  const NeoFileIconBadge({
    Key? key,
    required this.entry,
    this.size = 40,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final style = NeoFileTypeStyle.forEntry(entry);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isDark ? style.color.withOpacity(0.16) : style.bgColor,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: Icon(
        style.icon,
        size: size * 0.54,
        color: style.color,
      ),
    );
  }
}

/// Clean HyperOS v9 transfer queue card shared between mobile and desktop.
class NeoTransferJobCard extends StatelessWidget {
  final JobProgress job;
  final VoidCallback? onCancelOrRemove;
  final VoidCallback? onResume;
  final VoidCallback? onExportLocal;
  final String? exportTooltip;

  const NeoTransferJobCard({
    Key? key,
    required this.job,
    this.onCancelOrRemove,
    this.onResume,
    this.onExportLocal,
    this.exportTooltip,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final isDelete =
        job.type == JobType.deleteFile || job.type == JobType.deleteDir;
    final isActive =
        job.state == JobState.inProgress || job.state == JobState.none;
    final isDone = job.state == JobState.done;
    final isError = job.state == JobState.error;
    final isPaused = job.state == JobState.paused;
    final isSkipped = isDone && job.err == 'skipped';
    final isCanceled = isDone && job.err == 'cancel';

    final Color badgeColor;
    final Color badgeBg;
    final IconData badgeIcon;
    if (isError) {
      badgeColor = NeoGlassColors.danger;
      badgeBg = isDark
          ? NeoGlassColors.danger.withOpacity(0.16)
          : NeoGlassColors.dangerBg;
      badgeIcon = Icons.error_outline_rounded;
    } else if (isDone && !isCanceled) {
      badgeColor = NeoGlassColors.success;
      badgeBg = isDark
          ? NeoGlassColors.success.withOpacity(0.16)
          : NeoGlassColors.successBg;
      badgeIcon = Icons.check_rounded;
    } else if (isDelete) {
      badgeColor = NeoGlassColors.danger;
      badgeBg = isDark
          ? NeoGlassColors.danger.withOpacity(0.16)
          : NeoGlassColors.dangerBg;
      badgeIcon = Icons.delete_outline_rounded;
    } else if (job.isRemoteToLocal) {
      badgeColor = NeoGlassColors.accent;
      badgeBg = isDark
          ? NeoGlassColors.accent.withOpacity(0.16)
          : NeoGlassColors.accentSoft;
      badgeIcon = Icons.arrow_downward_rounded;
    } else {
      badgeColor = NeoGlassColors.accent;
      badgeBg = isDark
          ? NeoGlassColors.accent.withOpacity(0.16)
          : NeoGlassColors.accentSoft;
      badgeIcon = Icons.arrow_upward_rounded;
    }

    final displayName =
        job.fileName.isNotEmpty ? job.fileName : job.jobName;
    final clampedPercent = job.percent.isFinite
        ? job.percent.clamp(0.0, 1.0)
        : 0.0;

    String statusLine;
    if (isError) {
      final errDetail = job.err.trim();
      statusLine = errDetail.isNotEmpty ? '失败 · $errDetail' : '传输失败';
    } else if (isCanceled) {
      statusLine = '已取消';
    } else if (isSkipped) {
      statusLine = '已跳过（目标已存在）';
    } else if (isPaused) {
      statusLine = '已暂停 · 点击恢复继续传输';
    } else if (isDone) {
      final dir = isDelete
          ? '已删除'
          : (job.isRemoteToLocal ? '已下载' : '已发送');
      final sizeStr = job.totalSize > 0
          ? ' · ${readableFileSize(job.totalSize.toDouble())}'
          : '';
      final countStr =
          job.fileCount > 1 ? ' · ${job.fileCount} 项' : '';
      statusLine = '$dir$sizeStr$countStr';
    } else {
      final dir = isDelete
          ? '正在删除'
          : (job.isRemoteToLocal ? '下载中' : '发送中');
      final parts = <String>[dir];
      if (job.totalSize > 0) {
        parts.add(
            '${readableFileSize(job.finishedSize.toDouble())} / ${readableFileSize(job.totalSize.toDouble())}');
      }
      if (job.speed > 0) {
        parts.add('${readableFileSize(job.speed)}/s');
      }
      statusLine = parts.join(' · ');
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E2432) : NeoGlassColors.wellTop,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(badgeIcon, size: 17, color: badgeColor),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                      message: job.jobName.isNotEmpty ? job.jobName : displayName,
                      child: Text(
                        displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusLine,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isError ? NeoGlassColors.danger : subtle,
                      ),
                    ),
                  ],
                ),
              ),
              if (isPaused && onResume != null)
                IconButton(
                  tooltip: '继续传输',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.play_arrow_rounded,
                      size: 20, color: NeoGlassColors.accent),
                  onPressed: onResume,
                ),
              if (isDone &&
                  !isCanceled &&
                  !isDelete &&
                  job.isRemoteToLocal &&
                  onExportLocal != null)
                IconButton(
                  tooltip: exportTooltip ?? '另存到手机文件夹',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.save_alt_rounded,
                      size: 18, color: NeoGlassColors.accent),
                  onPressed: onExportLocal,
                ),
              if (onCancelOrRemove != null)
                IconButton(
                  tooltip: isActive ? '取消传输' : '移除记录',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    isActive ? Icons.close_rounded : Icons.clear_rounded,
                    size: 18,
                    color: muted,
                  ),
                  onPressed: onCancelOrRemove,
                ),
            ],
          ),
          if (isActive && job.type == JobType.transfer) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: job.totalSize > 0 ? clampedPercent : null,
                      minHeight: 5,
                      backgroundColor: isDark
                          ? Colors.white.withOpacity(0.08)
                          : Colors.black.withOpacity(0.07),
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        NeoGlassColors.accent,
                      ),
                    ),
                  ),
                ),
                if (job.totalSize > 0) ...[
                  const SizedBox(width: 8),
                  Text(
                    '${(clampedPercent * 100).round()}%',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                      color: subtle,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}
