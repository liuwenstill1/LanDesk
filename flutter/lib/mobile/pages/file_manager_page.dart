import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/neo_file_transfer_widgets.dart';
import 'package:flutter_hbb/common/neo_glass_theme.dart';
import 'package:flutter_hbb/models/file_model.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';

import '../../common.dart';
import '../../common/widgets/dialog.dart';
import '../../consts.dart';
import '../../utils/android_documents.dart';

class FileManagerPage extends StatefulWidget {
  FileManagerPage(
      {Key? key,
      required this.id,
      this.loginMethod = '',
      this.password,
      this.isSharedPassword,
      this.forceRelay})
      : super(key: key);
  final String id;
  final String loginMethod;
  final String? password;
  final bool? isSharedPassword;
  final bool? forceRelay;

  @override
  State<StatefulWidget> createState() => _FileManagerPageState();
}

enum SelectMode { local, remote, none }

extension SelectModeEq on SelectMode {
  bool eq(bool? currentIsLocal) {
    if (currentIsLocal == null) {
      return false;
    }
    if (currentIsLocal) {
      return this == SelectMode.local;
    } else {
      return this == SelectMode.remote;
    }
  }
}

extension SelectModeExt on Rx<SelectMode> {
  void toggle(bool currentIsLocal) {
    switch (value) {
      case SelectMode.local:
        value = SelectMode.none;
        break;
      case SelectMode.remote:
        value = SelectMode.none;
        break;
      case SelectMode.none:
        if (currentIsLocal) {
          value = SelectMode.local;
        } else {
          value = SelectMode.remote;
        }
        break;
    }
  }
}

const _kAndroidStagingDirName = '.neodesk_send';

class _FileManagerPageState extends State<FileManagerPage> {
  final model = gFFI.fileModel;
  final selectMode = SelectMode.none.obs;
  final _searchController = TextEditingController();
  final _searchQuery = ''.obs;
  final _breadCrumbScroller = ScrollController();
  final _listScrollController = ScrollController();

  // Default to Remote (电脑) so opening File Transfer immediately shows
  // the computer's files instead of an empty Android app sandbox folder.
  var showLocal = false;
  var _quickSending = false;
  var _transferBannerDismissed = false;
  int _lastJobCount = 0;

  FileController get currentFileController =>
      showLocal ? model.localController : model.remoteController;
  FileDirectory get currentDir => currentFileController.directory.value;
  DirectoryOptions get currentOptions => currentFileController.options.value;
  final _uniqueKey = UniqueKey();

  final List<Worker> _workers = [];

  @override
  void initState() {
    super.initState();
    gFFI.start(widget.id,
        isFileTransfer: true,
        loginMethod: widget.loginMethod,
        password: widget.password,
        isSharedPassword: widget.isSharedPassword,
        forceRelay: widget.forceRelay);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      gFFI.dialogManager
          .showLoading(translate('Connecting...'), onCancel: closeConnection);
    });
    gFFI.ffiModel.updateEventListener(gFFI.sessionId, widget.id);
    WakelockManager.enable(_uniqueKey);

    _workers.add(ever<FileDirectory>(model.localController.directory, (_) {
      if (showLocal) _scrollBreadCrumbToEnd();
    }));
    _workers.add(ever<FileDirectory>(model.remoteController.directory, (_) {
      if (!showLocal) _scrollBreadCrumbToEnd();
    }));
    _workers.add(ever<List<JobProgress>>(model.jobController.jobTable, (jobs) {
      if (jobs.length != _lastJobCount) {
        _lastJobCount = jobs.length;
        if (jobs.isNotEmpty && _transferBannerDismissed && mounted) {
          setState(() => _transferBannerDismissed = false);
        }
      }
    }));
  }

  @override
  void dispose() {
    for (final w in _workers) {
      w.dispose();
    }
    _searchController.dispose();
    _breadCrumbScroller.dispose();
    _listScrollController.dispose();
    model.close().whenComplete(() {
      gFFI.close();
      gFFI.dialogManager.dismissAll();
      WakelockManager.disable(_uniqueKey);
      _cleanupAndroidStagingDir();
    });
    model.jobController.clear();
    super.dispose();
  }

  Future<void> _cleanupAndroidStagingDir() async {
    if (!isAndroid) return;
    try {
      final ws = await AndroidDocuments.workspace();
      final dir = Directory(PathUtil.join(ws, _kAndroidStagingDirName, false));
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }

  void _scrollBreadCrumbToEnd() {
    Future.delayed(const Duration(milliseconds: 160), () {
      if (!mounted || !_breadCrumbScroller.hasClients) return;
      _breadCrumbScroller.animateTo(
        _breadCrumbScroller.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<T> _runAndroidDocumentPicker<T>(Future<T> Function() action) async {
    gFFI.ffiModel.beginAndroidDocumentPicker();
    try {
      return await action();
    } finally {
      gFFI.ffiModel.endAndroidDocumentPicker();
    }
  }

  String _sanitizeForTarget(String rawName, bool targetIsWindows) {
    var name = rawName.replaceAll('\\', '/').split('/').last.trim();
    if (name.isEmpty || name == '.' || name == '..') {
      name = 'file_${DateTime.now().millisecondsSinceEpoch}';
    }
    if (targetIsWindows) {
      name = name.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
    } else {
      name = name.replaceAll(RegExp(r'[/\x00]'), '_');
    }
    return name;
  }

  bool _ensureTargetWritable(DirectoryData targetData, {required bool isToRemote}) {
    if (targetData.directory.path.trim().isEmpty) {
      showToast(isToRemote ? '正在加载电脑目录，请稍候' : '正在准备手机存储目录，请稍候');
      return false;
    }
    if (!NeoFileTransferHelper.canWriteToTarget(targetData)) {
      showToast('请先进入电脑上的具体磁盘或文件夹再发送');
      return false;
    }
    return true;
  }

  /// Sends one or more entries immediately from the given side to the other side's
  /// current directory without requiring tab switching or paste gestures.
  void _transferEntriesImmediately(
    List<Entry> entries, {
    required bool fromLocal,
  }) {
    final validEntries = entries.where((e) => !e.isDrive).toList();
    if (validEntries.isEmpty) return;

    final sourceController =
        fromLocal ? model.localController : model.remoteController;
    final targetController =
        fromLocal ? model.remoteController : model.localController;
    final targetData = targetController.directoryData();
    if (!_ensureTargetWritable(targetData, isToRemote: fromLocal)) {
      return;
    }

    final batch = SelectedItems(isLocal: fromLocal);
    for (final e in validEntries) {
      batch.add(e);
    }
    if (mounted) {
      setState(() => _transferBannerDismissed = false);
    }
    sourceController.sendFiles(batch, targetData);
    HapticFeedback.lightImpact();

    final targetName = NeoFileTransferHelper.shortFolderName(
      targetData.directory.path,
      homePath: targetData.options.home,
      isAndroidLocal: !fromLocal && isAndroid,
      isWindows: targetData.options.isWindows,
    );
    final verb = fromLocal ? '发送到电脑' : '下载到手机';
    final countText =
        validEntries.length == 1 ? validEntries.first.name : '${validEntries.length} 项';
    showToast('已开始$verb（$targetName）：$countText');
  }

  /// 1-tap send photos & videos from native gallery straight to remote PC folder.
  Future<void> _quickSendMediaToRemote() async {
    if (_quickSending) return;
    final remoteData = model.remoteController.directoryData();
    if (!_ensureTargetWritable(remoteData, isToRemote: true)) return;

    setState(() => _quickSending = true);
    try {
      final picked = await _runAndroidDocumentPicker(
        () => ImagePicker().pickMultipleMedia(),
      );
      if (picked.isEmpty || !mounted) return;

      final targetIsWin = remoteData.options.isWindows;
      final usedNames = <String>{};
      final items = SelectedItems(isLocal: true);
      for (final xfile in picked) {
        final f = File(xfile.path);
        if (!await f.exists()) continue;
        final rawName = xfile.name.isNotEmpty
            ? xfile.name
            : xfile.path.split('/').last;
        final safeName = NeoFileTransferHelper.uniqueStagingName(
          _sanitizeForTarget(rawName, targetIsWin),
          usedNames,
        );
        final size = await f.length();
        items.add(Entry()
          ..entryType = 4
          ..name = safeName
          ..path = xfile.path
          ..size = size);
      }

      if (items.items.isEmpty) {
        showToast('未能读取所选照片或视频');
        return;
      }

      setState(() => _transferBannerDismissed = false);
      await model.localController.sendFiles(items, remoteData);
      final targetName = NeoFileTransferHelper.shortFolderName(
        remoteData.directory.path,
        homePath: remoteData.options.home,
        isWindows: targetIsWin,
      );
      showToast('正在发送 ${items.items.length} 个媒体文件到 $targetName');
    } catch (e) {
      debugPrint('Quick send media failed: $e');
      showToast('选择照片/视频失败');
    } finally {
      if (mounted) setState(() => _quickSending = false);
    }
  }

  /// 1-tap send any files from the phone's system document picker straight to remote PC folder.
  Future<void> _quickSendFilesToRemote() async {
    if (_quickSending) return;
    final remoteData = model.remoteController.directoryData();
    if (!_ensureTargetWritable(remoteData, isToRemote: true)) return;

    setState(() => _quickSending = true);
    try {
      final targetIsWin = remoteData.options.isWindows;
      final items = SelectedItems(isLocal: true);
      var failedCount = 0;

      if (isAndroid) {
        final selectedFiles = await _runAndroidDocumentPicker(() =>
            gFFI.invokeMethodWithResult<List<dynamic>>(
                AndroidChannel.kPickImportFiles));
        if (selectedFiles == null || selectedFiles.isEmpty || !mounted) return;

        final workspace = await AndroidDocuments.workspace();
        final stagingDir =
            Directory(PathUtil.join(workspace, _kAndroidStagingDirName, false));
        await stagingDir.create(recursive: true);

        final usedNames = <String>{};
        for (final selected in selectedFiles) {
          final map = selected as Map<dynamic, dynamic>;
          final uri = map['uri'] as String?;
          final rawName = map['name'] as String?;
          if (uri == null || rawName == null) {
            failedCount++;
            continue;
          }
          final safeName = NeoFileTransferHelper.uniqueStagingName(
            _sanitizeForTarget(rawName, targetIsWin),
            usedNames,
          );
          final destPath = PathUtil.join(stagingDir.path, safeName, false);
          try {
            final ok = await gFFI.invokeMethod(AndroidChannel.kImportFile, {
              'uri': uri,
              'path': destPath,
              'overwrite': true,
            });
            if (ok == true) {
              final f = File(destPath);
              final size = await f.exists() ? await f.length() : 0;
              items.add(Entry()
                ..entryType = 4
                ..name = safeName
                ..path = destPath
                ..size = size);
            } else {
              failedCount++;
            }
          } catch (e) {
            failedCount++;
            debugPrint('Failed to stage $safeName for direct send: $e');
          }
        }
      } else {
        final result = await FilePicker.platform.pickFiles(allowMultiple: true);
        if (result == null || result.files.isEmpty || !mounted) return;
        final usedNames = <String>{};
        for (final pf in result.files) {
          final p = pf.path;
          if (p == null || p.isEmpty) continue;
          final f = File(p);
          if (!await f.exists()) continue;
          final safeName = NeoFileTransferHelper.uniqueStagingName(
            _sanitizeForTarget(pf.name, targetIsWin),
            usedNames,
          );
          items.add(Entry()
            ..entryType = 4
            ..name = safeName
            ..path = p
            ..size = pf.size);
        }
      }

      if (items.items.isEmpty) {
        if (failedCount > 0) showToast('读取手机文件失败');
        return;
      }

      setState(() => _transferBannerDismissed = false);
      await model.localController.sendFiles(items, remoteData);
      final targetName = NeoFileTransferHelper.shortFolderName(
        remoteData.directory.path,
        homePath: remoteData.options.home,
        isWindows: targetIsWin,
      );
      if (failedCount > 0) {
        showToast('正在发送 ${items.items.length} 个文件到 $targetName（$failedCount 个读取失败）');
      } else {
        showToast('正在发送 ${items.items.length} 个文件到 $targetName');
      }
    } catch (e) {
      debugPrint('Quick send files failed: $e');
      showToast('发送手机文件失败');
    } finally {
      if (mounted) setState(() => _quickSending = false);
    }
  }

  Future<void> _changeLocalStorage({required bool workspace}) async {
    try {
      final path = workspace
          ? await AndroidDocuments.workspace()
          : (await AndroidDocuments.selectFolder())?['path'] as String?;
      if (path == null || !mounted) return;
      final previousHome = model.localController.homePath;
      model.localController.homePath = path;
      try {
        if (await model.localController.openDirectory(path, isBack: true)) {
          model.localController.history.clear();
          final label = NeoFileTransferHelper.shortFolderName(
            path,
            homePath: path,
            isAndroidLocal: true,
          );
          showToast('手机目录已切换为：$label');
        } else {
          model.localController.homePath = previousHome;
        }
      } catch (_) {
        model.localController.homePath = previousHome;
        rethrow;
      }
    } catch (error) {
      showToast(error.toString());
    }
  }

  Future<void> _showAndroidStoragePickerSheet() async {
    if (!isAndroid) return;
    final currentLocal = model.localController.directory.value.path;
    final isUsingSaf = AndroidDocuments.isPath(currentLocal);

    await showNeoSheet<void>(
      context: context,
      builder: (ctx) => NeoSheet(
        title: '选择手机保存目录',
        subtitle: '从电脑下载的文件将保存到这里，也可浏览并发送此目录里的文件',
        cancelLabel: '关闭',
        onCancel: () => Navigator.of(ctx).pop(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildStorageChoiceTile(
              ctx: ctx,
              icon: Icons.folder_open_rounded,
              iconColor: NeoGlassColors.accent,
              title: '授权手机文件夹（推荐）',
              subtitle: '选择系统的 Download、Documents 等目录，下载后手机自带文件管理器直接可见',
              selected: isUsingSaf,
              onTap: () {
                Navigator.of(ctx).pop();
                _changeLocalStorage(workspace: false);
              },
            ),
            const SizedBox(height: 10),
            _buildStorageChoiceTile(
              ctx: ctx,
              icon: Icons.storage_rounded,
              iconColor: const Color(0xFF64748B),
              title: 'NeoDesk 应用存储',
              subtitle: '无需额外授权，下载后可通过「另存为」导出到任意目录',
              selected: !isUsingSaf,
              onTap: () {
                Navigator.of(ctx).pop();
                _changeLocalStorage(workspace: true);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStorageChoiceTile({
    required BuildContext ctx,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final ink = NeoGlassColors.primaryText(ctx);
    final subtle = NeoGlassColors.secondaryText(ctx);
    return Material(
      color: selected ? NeoGlassColors.accentSoft : NeoGlassColors.wellTop,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 22, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: subtle, height: 1.35),
                    ),
                  ],
                ),
              ),
              if (selected)
                const Icon(Icons.check_circle_rounded,
                    size: 20, color: NeoGlassColors.accent),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportFilePath(String path) async {
    try {
      final exported = await _runAndroidDocumentPicker(() =>
          gFFI.invokeMethod(AndroidChannel.kExportFile, {'path': path}));
      if (exported == true) {
        showToast('已另存到手机目录');
      }
    } catch (e) {
      debugPrint('Failed to export $path: $e');
      showToast('另存失败');
    }
  }

  Future<void> _exportItems(SelectedItems items) async {
    await _exportPaths(items.items.map((e) => e.path));
  }

  Future<void> _exportLogs() async {
    final String home;
    try {
      home = await AndroidDocuments.workspace();
    } catch (error) {
      showToast(error.toString());
      return;
    }
    final appDir = PathUtil.join(home, appName, false);
    final paths = [
      PathUtil.join(appDir, 'Logs', false),
      PathUtil.join(appDir, 'ScreenRecord', false),
    ].where((p) => File(p).existsSync() || Directory(p).existsSync()).toList();
    await _exportPaths(paths, includeDocumentLogs: true);
  }

  Future<void> _exportPaths(Iterable<String> paths,
      {bool includeDocumentLogs = false}) async {
    try {
      final result = await _runAndroidDocumentPicker(() => gFFI
              .invokeMethodWithResult<Map<dynamic, dynamic>>(
                  AndroidChannel.kExportFiles, {
            'paths': paths.toList(),
            if (includeDocumentLogs) 'documentLogs': true,
          }));
      if (result == null) return;
      final exported = result['exported'] as int? ?? 0;
      final failed = result['failed'] as int? ?? 0;
      if (includeDocumentLogs && exported > 0 && failed > 0) {
        showToast('导出完成：成功 $exported，失败 $failed');
      } else if (failed > 0 || (includeDocumentLogs && exported == 0)) {
        showToast('导出失败');
      } else if (exported > 0) {
        showToast('已导出 $exported 项');
      }
    } catch (e) {
      debugPrint('Failed to export paths: $e');
      showToast('导出失败');
    }
  }

  Future<void> _importFolder() async {
    final importController = model.localController;
    final importDirectory = importController.directory.value.path;
    final importIsWindows = importController.options.value.isWindows;
    if (importDirectory.isEmpty || AndroidDocuments.isPath(importDirectory)) {
      showToast('请先切换到 NeoDesk 应用存储后再导入文件夹');
      return;
    }
    try {
      final picked = await _runAndroidDocumentPicker(() =>
          gFFI.invokeMethodWithResult<Map<dynamic, dynamic>>(
              AndroidChannel.kPickImportDirectory));
      if (picked == null || picked.isEmpty) return;
      final uri = picked['uri'] as String?;
      final name =
          (picked['name'] as String?)?.replaceAll('\\', '/').split('/').last;
      if (uri == null ||
          name == null ||
          name == '.' ||
          name == '..' ||
          !PathUtil.validName(name, importIsWindows)) {
        showToast('文件夹名称无效');
        return;
      }
      final destination = PathUtil.join(importDirectory, name, importIsWindows);
      final destinationType = await FileSystemEntity.type(destination);
      var overwrite = false;
      if (destinationType == FileSystemEntityType.directory) {
        final overwriteResult = await model.showFileConfirmDialog(
            translate('Overwrite'), destination, false, false);
        if (overwriteResult != true) return;
        overwrite = true;
      } else if (destinationType != FileSystemEntityType.notFound) {
        showToast('目标位置已存在同名文件');
        return;
      }
      final success = await gFFI.invokeMethod(AndroidChannel.kImportDirectory,
          {'uri': uri, 'path': destination, 'overwrite': overwrite});
      showToast(success == true ? '导入文件夹成功' : '导入文件夹失败');
    } catch (e) {
      debugPrint('Failed to import folder: $e');
      showToast('导入文件夹失败');
    }
    await importController.refresh();
  }

  void _showCreateFolderDialog() {
    if (!NeoFileTransferHelper.canWriteToTarget(
        currentFileController.directoryData())) {
      showToast('当前根目录无法新建文件夹，请先进入具体文件夹');
      return;
    }
    final nameCtrl = TextEditingController();
    String? errorText;
    showNeoSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          void submit() {
            final value = nameCtrl.text.trim();
            if (value.isEmpty) {
              setSheetState(() => errorText = '请输入文件夹名称');
              return;
            }
            if (!PathUtil.validName(value, currentOptions.isWindows)) {
              setSheetState(() => errorText = '文件夹名称包含非法字符');
              return;
            }
            currentFileController.createDir(PathUtil.join(
              currentDir.path,
              value,
              currentOptions.isWindows,
            ));
            Navigator.of(ctx).pop();
            showToast('已创建文件夹：$value');
          }

          return NeoSheet(
            title: '新建文件夹',
            subtitle: showLocal ? '在手机当前目录中创建' : '在电脑当前目录中创建',
            cancelLabel: '取消',
            onCancel: () => Navigator.of(ctx).pop(),
            primaryLabel: '创建',
            onPrimary: submit,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                NeoRecessedWell(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  child: TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      hintText: '输入文件夹名称',
                    ),
                    onChanged: (_) {
                      if (errorText != null) {
                        setSheetState(() => errorText = null);
                      }
                    },
                    onSubmitted: (_) => submit(),
                  ),
                ),
                if (errorText != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    errorText!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: NeoGlassColors.danger,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  void _showSortSheet() {
    const labels = {
      SortBy.name: ('按名称', Icons.sort_by_alpha_rounded),
      SortBy.modified: ('按修改时间', Icons.schedule_rounded),
      SortBy.size: ('按大小', Icons.data_usage_rounded),
      SortBy.type: ('按文件类型', Icons.category_outlined),
    };
    showNeoSheet<void>(
      context: context,
      builder: (ctx) => NeoSheet(
        title: '排序方式',
        cancelLabel: '完成',
        onCancel: () => Navigator.of(ctx).pop(),
        child: Obx(() {
          final currentSort = currentFileController.sortBy.value;
          final asc = currentFileController.sortAscending;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: SortBy.values.map((sort) {
              final meta = labels[sort]!;
              final selected = currentSort == sort;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: selected
                      ? NeoGlassColors.accentSoft
                      : NeoGlassColors.wellTop,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      final nextAsc = selected ? !asc : true;
                      currentFileController.changeSortStyle(
                        sort,
                        ascending: nextAsc,
                      );
                      Navigator.of(ctx).pop();
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 13),
                      child: Row(
                        children: [
                          Icon(
                            meta.$2,
                            size: 20,
                            color: selected
                                ? NeoGlassColors.accent
                                : NeoGlassColors.secondaryText(ctx),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              meta.$1,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: NeoGlassColors.primaryText(ctx),
                              ),
                            ),
                          ),
                          if (selected)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  asc ? '升序' : '降序',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: NeoGlassColors.accent,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  asc
                                      ? Icons.arrow_upward_rounded
                                      : Icons.arrow_downward_rounded,
                                  size: 16,
                                  color: NeoGlassColors.accent,
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          );
        }),
      ),
    );
  }

  void _showEntryActionSheet(Entry entry, {required bool isLocal}) {
    final style = NeoFileTypeStyle.forEntry(entry);
    final sizeStr =
        entry.isFile ? readableFileSize(entry.size.toDouble()) : '文件夹';
    final timeStr = NeoFileTransferHelper.formatModifiedTime(entry.modifiedTime);
    final canRename =
        !entry.isDrive && versionCmp(gFFI.ffiModel.pi.version, '1.3.0') >= 0;
    final canExport = isAndroid &&
        isLocal &&
        entry.isFile &&
        !AndroidDocuments.isPath(entry.path);
    final otherData = (isLocal ? model.remoteController : model.localController)
        .directoryData();
    final targetName = NeoFileTransferHelper.shortFolderName(
      otherData.directory.path,
      homePath: otherData.options.home,
      isAndroidLocal: !isLocal && isAndroid,
      isWindows: otherData.options.isWindows,
    );

    showNeoSheet<void>(
      context: context,
      builder: (ctx) {
        final ink = NeoGlassColors.primaryText(ctx);
        final subtle = NeoGlassColors.secondaryText(ctx);
        final muted = NeoGlassColors.mutedText(ctx);

        Widget actionTile({
          required IconData icon,
          required String label,
          required VoidCallback onTap,
          bool danger = false,
        }) {
          final color = danger ? NeoGlassColors.danger : ink;
          final bg = danger ? NeoGlassColors.dangerBg : NeoGlassColors.wellTop;
          return Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Material(
                color: bg,
                borderRadius: BorderRadius.circular(14),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    Navigator.of(ctx).pop();
                    onTap();
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 20, color: color),
                        const SizedBox(height: 5),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: color,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return NeoSheet(
          cancelLabel: '取消',
          onCancel: () => Navigator.of(ctx).pop(),
          primaryLabel: isLocal ? '发送到电脑 ($targetName)' : '下载到手机 ($targetName)',
          onPrimary: () {
            Navigator.of(ctx).pop();
            _transferEntriesImmediately([entry], fromLocal: isLocal);
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NeoFileIconBadge(entry: entry, size: 54),
              const SizedBox(height: 12),
              Text(
                entry.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                [
                  style.categoryLabel,
                  sizeStr,
                  if (timeStr.isNotEmpty) timeStr,
                ].join(' · '),
                style: TextStyle(fontSize: 12.5, color: subtle),
              ),
              const SizedBox(height: 4),
              Text(
                NeoFileTransferHelper.friendlyPath(
                  entry.path,
                  homePath: (isLocal
                          ? model.localController
                          : model.remoteController)
                      .homePath,
                  isAndroidLocal: isLocal && isAndroid,
                  isWindows: (isLocal
                          ? model.localController
                          : model.remoteController)
                      .options
                      .value
                      .isWindows,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: muted),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  if (canExport)
                    actionTile(
                      icon: Icons.save_alt_rounded,
                      label: '另存为',
                      onTap: () => _exportFilePath(entry.path),
                    ),
                  if (canRename)
                    actionTile(
                      icon: Icons.drive_file_rename_outline_rounded,
                      label: '重命名',
                      onTap: () => (isLocal
                              ? model.localController
                              : model.remoteController)
                          .renameAction(entry, isLocal),
                    ),
                  actionTile(
                    icon: Icons.checklist_rounded,
                    label: '多选',
                    onTap: () => _enterSelectModeWith(entry, isLocal: isLocal),
                  ),
                  actionTile(
                    icon: Icons.delete_outline_rounded,
                    label: '删除',
                    danger: true,
                    onTap: () {
                      final items = SelectedItems(isLocal: isLocal)..add(entry);
                      (isLocal ? model.localController : model.remoteController)
                          .removeAction(items);
                    },
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _enterSelectModeWith(Entry entry, {required bool isLocal}) {
    model.localController.selectedItems.clear();
    model.remoteController.selectedItems.clear();
    selectMode.value = isLocal ? SelectMode.local : SelectMode.remote;
    if (!entry.isDrive) {
      (isLocal ? model.localController : model.remoteController)
          .selectedItems
          .add(entry);
    }
    setState(() {});
  }

  void _showTransferQueueSheet() {
    showNeoSheet<void>(
      context: context,
      builder: (ctx) => Obx(() {
        final jobs = model.jobController.jobTable;
        final summary = NeoTransferSummary.fromJobs(jobs);
        final hasFinished = summary.doneCount > 0 || summary.errorCount > 0;

        return NeoSheet(
          title: '传输任务',
          subtitle: jobs.isEmpty
              ? '暂无传输记录'
              : '共 ${summary.totalCount} 项'
                  '${summary.activeCount > 0 ? ' · ${summary.activeCount} 进行中' : ''}'
                  '${summary.doneCount > 0 ? ' · ${summary.doneCount} 已完成' : ''}'
                  '${summary.errorCount > 0 ? ' · ${summary.errorCount} 失败' : ''}',
          cancelLabel: '关闭',
          onCancel: () => Navigator.of(ctx).pop(),
          primaryLabel: hasFinished ? '清空已完成' : null,
          onPrimary: hasFinished
              ? () {
                  jobs.removeWhere((j) =>
                      j.state == JobState.done || j.state == JobState.error);
                  if (jobs.isEmpty) {
                    Navigator.of(ctx).pop();
                  }
                }
              : null,
          child: jobs.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.swap_vert_circle_outlined,
                        size: 44,
                        color: NeoGlassColors.mutedText(ctx),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '点击文件旁的下载/发送按钮即可开始传输',
                        style: TextStyle(
                          fontSize: 13,
                          color: NeoGlassColors.secondaryText(ctx),
                        ),
                      ),
                    ],
                  ),
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.48,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: jobs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final reversedIndex = jobs.length - 1 - idx;
                      final job = jobs[reversedIndex];
                      final localDir = model.localController.directory.value.path;
                      final candidatePath = isAndroid &&
                              job.isRemoteToLocal &&
                              job.fileName.isNotEmpty &&
                              !AndroidDocuments.isPath(localDir)
                          ? PathUtil.join(localDir, job.fileName, false)
                          : null;
                      final canExportDone = candidatePath != null &&
                          File(candidatePath).existsSync();

                      return NeoTransferJobCard(
                        job: job,
                        onResume: job.state == JobState.paused
                            ? () => model.jobController.resumeJob(job.id)
                            : null,
                        onExportLocal: canExportDone
                            ? () {
                                Navigator.of(ctx).pop();
                                _exportFilePath(candidatePath);
                              }
                            : null,
                        onCancelOrRemove: () {
                          final active = job.state == JobState.inProgress ||
                              job.state == JobState.none;
                          if (active) {
                            model.jobController.cancelJob(job.id);
                          }
                          jobs.removeAt(reversedIndex);
                        },
                      );
                    },
                  ),
                ),
        );
      }),
    );
  }

  void _switchTab(bool toLocal) {
    if (showLocal == toLocal) return;
    HapticFeedback.selectionClick();
    _searchController.clear();
    _searchQuery.value = '';
    setState(() => showLocal = toLocal);
    _scrollBreadCrumbToEnd();
  }

  void _exitSelectMode() {
    model.localController.selectedItems.clear();
    model.remoteController.selectedItems.clear();
    selectMode.value = SelectMode.none;
    setState(() {});
  }

  SelectedItems? getActiveSelectedItems() {
    final localSelectedItems = model.localController.selectedItems;
    final remoteSelectedItems = model.remoteController.selectedItems;

    if (localSelectedItems.items.isNotEmpty &&
        remoteSelectedItems.items.isNotEmpty) {
      debugPrint('Wrong SelectedItems state, reset');
      localSelectedItems.clear();
      remoteSelectedItems.clear();
    }

    if (localSelectedItems.items.isEmpty && remoteSelectedItems.items.isEmpty) {
      return null;
    }

    if (localSelectedItems.items.length > remoteSelectedItems.items.length) {
      return localSelectedItems;
    } else {
      return remoteSelectedItems;
    }
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        if (selectMode.value != SelectMode.none) {
          _exitSelectMode();
          return false;
        }
        if (_searchQuery.value.isNotEmpty) {
          _searchController.clear();
          _searchQuery.value = '';
          return false;
        }
        if (currentFileController.history.isNotEmpty) {
          currentFileController.goBack();
          return false;
        }
        clientClose(gFFI.sessionId, gFFI);
        return false;
      },
      child: NeoGlassBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                _buildTopBar(context),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: _buildSegmentedSwitch(context),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _buildDestinationBanner(context),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _buildPathAndSearchCard(context),
                ),
                Expanded(
                  child: _buildFileListArea(context),
                ),
                _buildBottomRegion(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final peerLabel = widget.id.isNotEmpty ? widget.id : '远程设备';

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Row(
        children: [
          NeoIconButton(
            tooltip: '返回',
            icon: Icons.arrow_back_ios_new_rounded,
            size: 38,
            onPressed: () => clientClose(gFFI.sessionId, gFFI),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '文件传输',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ink,
                    height: 1.15,
                  ),
                ),
                Text(
                  peerLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: muted,
                  ),
                ),
              ],
            ),
          ),
          Obx(() {
            final summary =
                NeoTransferSummary.fromJobs(model.jobController.jobTable);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                NeoIconButton(
                  tooltip: '传输任务',
                  icon: Icons.swap_vert_rounded,
                  iconColor: summary.isTransferring
                      ? NeoGlassColors.accent
                      : null,
                  size: 38,
                  onPressed: _showTransferQueueSheet,
                ),
                if (summary.hasJobs)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: summary.errorCount > 0
                            ? NeoGlassColors.danger
                            : (summary.isTransferring
                                ? NeoGlassColors.accent
                                : NeoGlassColors.success),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '${summary.activeCount > 0 ? summary.activeCount : summary.totalCount}',
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          }),
          const SizedBox(width: 8),
          _buildMoreMenuButton(context),
        ],
      ),
    );
  }

  Widget _buildMoreMenuButton(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? const Color(0xFF171C27) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: PopupMenuButton<String>(
        tooltip: '更多操作',
        icon: Icon(
          Icons.more_horiz_rounded,
          size: 20,
          color: NeoGlassColors.secondaryText(context),
        ),
        itemBuilder: (context) => [
          const PopupMenuItem(
            value: 'folder',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.create_new_folder_outlined, size: 20),
              title: Text('新建文件夹'),
            ),
          ),
          PopupMenuItem(
            value: 'select',
            enabled: currentDir.path != '/',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.checklist_rounded, size: 20),
              title: Text(selectMode.value == SelectMode.none ? '多选文件' : '退出多选'),
            ),
          ),
          PopupMenuItem(
            value: 'hidden',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                currentOptions.showHidden
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_outlined,
                size: 20,
              ),
              title: Text(currentOptions.showHidden ? '隐藏系统文件' : '显示隐藏文件'),
            ),
          ),
          const PopupMenuItem(
            value: 'refresh',
            child: ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.refresh_rounded, size: 20),
              title: Text('刷新列表'),
            ),
          ),
          if (isAndroid) ...[
            const PopupMenuDivider(),
            const PopupMenuItem(
              value: 'choose_storage',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.folder_special_outlined, size: 20),
                title: Text('切换手机保存目录'),
              ),
            ),
            if (!AndroidDocuments.isPath(model.localController.directory.value.path))
              const PopupMenuItem(
                value: 'import_folder',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.drive_folder_upload_outlined, size: 20),
                  title: Text('导入手机文件夹到存储'),
                ),
              ),
            const PopupMenuItem(
              value: 'export_logs',
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.article_outlined, size: 20),
                title: Text('导出运行日志'),
              ),
            ),
          ],
        ],
        onSelected: (v) {
          switch (v) {
            case 'folder':
              _showCreateFolderDialog();
              break;
            case 'select':
              if (selectMode.value != SelectMode.none) {
                _exitSelectMode();
              } else {
                model.localController.selectedItems.clear();
                model.remoteController.selectedItems.clear();
                selectMode.value = showLocal ? SelectMode.local : SelectMode.remote;
                setState(() {});
              }
              break;
            case 'hidden':
              currentFileController.toggleShowHidden();
              setState(() {});
              break;
            case 'refresh':
              currentFileController.refresh();
              break;
            case 'choose_storage':
              _showAndroidStoragePickerSheet();
              break;
            case 'import_folder':
              _importFolder();
              break;
            case 'export_logs':
              _exportLogs();
              break;
          }
        },
      ),
    );
  }

  Widget _buildSegmentedSwitch(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);

    Widget tabButton({
      required bool active,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              color: active
                  ? (isDark ? const Color(0xFF232A3A) : Colors.white)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 17,
                  color: active ? NeoGlassColors.accent : muted,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? ink : muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141923) : const Color(0xFFE9EBEF),
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        children: [
          tabButton(
            active: !showLocal,
            icon: Icons.computer_rounded,
            label: '电脑文件',
            onTap: () => _switchTab(false),
          ),
          tabButton(
            active: showLocal,
            icon: Icons.smartphone_rounded,
            label: '手机文件',
            onTap: () => _switchTab(true),
          ),
        ],
      ),
    );
  }

  Widget _buildDestinationBanner(BuildContext context) {
    return Obx(() {
      final otherController =
          showLocal ? model.remoteController : model.localController;
      final otherPath = otherController.directory.value.path;
      final otherOpts = otherController.options.value;
      final shortTarget = NeoFileTransferHelper.shortFolderName(
        otherPath,
        homePath: otherOpts.home,
        isAndroidLocal: !showLocal && isAndroid,
        isWindows: otherOpts.isWindows,
      );
      final isDark = Theme.of(context).brightness == Brightness.dark;
      final subtle = NeoGlassColors.secondaryText(context);
      final needsDrive = showLocal &&
          otherOpts.isWindows &&
          otherPath == '/';

      return Material(
        color: isDark
            ? NeoGlassColors.accent.withOpacity(0.12)
            : NeoGlassColors.accentSoft.withOpacity(0.72),
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (!showLocal && isAndroid) {
              _showAndroidStoragePickerSheet();
            } else {
              _switchTab(!showLocal);
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(
                  showLocal
                      ? Icons.upload_rounded
                      : Icons.download_rounded,
                  size: 15,
                  color: needsDrive
                      ? NeoGlassColors.warning
                      : NeoGlassColors.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    showLocal
                        ? (needsDrive
                            ? '发往电脑：请先在「电脑文件」选择磁盘'
                            : '发送到电脑：$shortTarget')
                        : '下载保存到手机：$shortTarget',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: subtle,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  !showLocal && isAndroid ? '更换目录' : '查看',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: NeoGlassColors.accent,
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: NeoGlassColors.accent,
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _buildPathAndSearchCard(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);

    return NeoGlassCard(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      borderRadius: 18,
      child: Column(
        children: [
          // Row 1: Home / Up / Drives or Switch Folder + Breadcrumbs
          Obx(() {
            final ctrl = currentFileController;
            final dirPath = ctrl.directory.value.path;
            final opts = ctrl.options.value;
            final isWin = opts.isWindows;
            final segments = _buildBreadcrumbSegments(dirPath, opts, showLocal);

            return SizedBox(
              height: 34,
              child: Row(
                children: [
                  _miniNavBtn(
                    icon: Icons.home_rounded,
                    tooltip: '主目录',
                    onTap: ctrl.goToHomeDirectory,
                  ),
                  const SizedBox(width: 4),
                  _miniNavBtn(
                    icon: Icons.arrow_upward_rounded,
                    tooltip: '上一级',
                    onTap: ctrl.goToParentDirectory,
                  ),
                  if (!showLocal && isWin) ...[
                    const SizedBox(width: 4),
                    _miniNavChip(
                      label: '磁盘',
                      icon: Icons.storage_rounded,
                      onTap: () => ctrl.openDirectory('/'),
                    ),
                  ] else if (showLocal && isAndroid) ...[
                    const SizedBox(width: 4),
                    _miniNavChip(
                      label: '换目录',
                      icon: Icons.folder_open_rounded,
                      onTap: _showAndroidStoragePickerSheet,
                    ),
                  ],
                  const SizedBox(width: 6),
                  Expanded(
                    child: ListView.separated(
                      controller: _breadCrumbScroller,
                      scrollDirection: Axis.horizontal,
                      itemCount: segments.length,
                      separatorBuilder: (_, __) => Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: muted,
                      ),
                      itemBuilder: (_, idx) {
                        final seg = segments[idx];
                        final isLast = idx == segments.length - 1;
                        return Center(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: isLast ? null : seg.onTap,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 4),
                              child: Text(
                                seg.label,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: isLast
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: isLast
                                      ? ink
                                      : NeoGlassColors.secondaryText(context),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          // Row 2: Search input + Sort pill
          Row(
            children: [
              Expanded(
                child: NeoRecessedWell(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  borderRadius: 12,
                  child: SizedBox(
                    height: 36,
                    child: Row(
                      children: [
                        Icon(Icons.search_rounded, size: 17, color: muted),
                        const SizedBox(width: 6),
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            style: TextStyle(fontSize: 13.5, color: ink),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: '搜索当前文件夹…',
                              hintStyle: TextStyle(fontSize: 13, color: muted),
                            ),
                            onChanged: (v) => _searchQuery.value = v,
                          ),
                        ),
                        Obx(() => _searchQuery.value.isNotEmpty
                            ? GestureDetector(
                                onTap: () {
                                  _searchController.clear();
                                  _searchQuery.value = '';
                                },
                                child: Icon(Icons.close_rounded,
                                    size: 17, color: muted),
                              )
                            : const SizedBox.shrink()),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Obx(() {
                final sort = currentFileController.sortBy.value;
                final asc = currentFileController.sortAscending;
                final sortText = switch (sort) {
                  SortBy.name => '名称',
                  SortBy.modified => '时间',
                  SortBy.size => '大小',
                  SortBy.type => '类型',
                };
                return Material(
                  color: isDark
                      ? const Color(0xFF1E2432)
                      : NeoGlassColors.wellTop,
                  borderRadius: BorderRadius.circular(12),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _showSortSheet,
                    child: SizedBox(
                      height: 36,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              sortText,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: NeoGlassColors.secondaryText(context),
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              asc
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded,
                              size: 14,
                              color: NeoGlassColors.secondaryText(context),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniNavBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: NeoGlassColors.wellTop,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 30,
            height: 30,
            child: Icon(
              icon,
              size: 16,
              color: NeoGlassColors.secondaryText(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _miniNavChip({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: NeoGlassColors.accentSoft,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: NeoGlassColors.accent),
              const SizedBox(width: 3),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: NeoGlassColors.accent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<_BreadSegment> _buildBreadcrumbSegments(
    String dirPath,
    DirectoryOptions opts,
    bool isLocal,
  ) {
    final ctrl = isLocal ? model.localController : model.remoteController;
    final isWin = opts.isWindows;
    if (dirPath.isEmpty) {
      return [_BreadSegment(label: '加载中…', onTap: () {})];
    }
    if (isWin && dirPath == '/') {
      return [_BreadSegment(label: '此电脑', onTap: () => ctrl.openDirectory('/'))];
    }
    if (isLocal && isAndroid && AndroidDocuments.isPath(dirPath)) {
      final rootMatch =
          RegExp(r'^/@rustdesk/tree/[^/]+/[^/]+').stringMatch(dirPath);
      final display = AndroidDocuments.displayPath(dirPath);
      final parts = display.split('/').where((s) => s.isNotEmpty).toList();
      if (rootMatch == null || parts.isEmpty) {
        return [_BreadSegment(label: display, onTap: () {})];
      }
      final result = <_BreadSegment>[];
      var acc = rootMatch;
      result.add(_BreadSegment(
        label: parts.first,
        onTap: () => ctrl.openDirectory(rootMatch),
      ));
      for (var i = 1; i < parts.length; i++) {
        acc = '$acc/${parts[i]}';
        final target = acc;
        result.add(_BreadSegment(
          label: parts[i],
          onTap: () => ctrl.openDirectory(target),
        ));
      }
      return result;
    }

    if (isLocal && isAndroid && opts.home.isNotEmpty) {
      final normHome = PathUtil.posixContext.normalize(opts.home);
      final normDir = PathUtil.posixContext.normalize(dirPath);
      if (normDir == normHome ||
          PathUtil.posixContext.isWithin(normHome, normDir)) {
        final result = <_BreadSegment>[
          _BreadSegment(
            label: 'NeoDesk 存储',
            onTap: () => ctrl.openDirectory(opts.home),
          ),
        ];
        if (normDir != normHome) {
          final rel = PathUtil.posixContext.relative(normDir, from: normHome);
          final parts = rel.split('/').where((s) => s.isNotEmpty).toList();
          var acc = opts.home;
          for (final part in parts) {
            acc = PathUtil.join(acc, part, false);
            final target = acc;
            result.add(_BreadSegment(
              label: part,
              onTap: () => ctrl.openDirectory(target),
            ));
          }
        }
        return result;
      }
    }

    final parts = PathUtil.split(dirPath, isWin);
    if (parts.isEmpty) {
      return [_BreadSegment(label: dirPath, onTap: () {})];
    }
    final result = <_BreadSegment>[];
    for (var i = 0; i < parts.length; i++) {
      final sub = parts.sublist(0, i + 1);
      var target = '';
      for (final p in sub) {
        target = PathUtil.join(target, p, isWin);
      }
      final label = (parts[i] == '/' && i == 0) ? '根目录' : parts[i];
      final dest = target;
      result.add(_BreadSegment(
        label: label,
        onTap: () => ctrl.openDirectory(dest),
      ));
    }
    return result;
  }

  Widget _buildFileListArea(BuildContext context) {
    return Obx(() {
      final ctrl = currentFileController;
      final dir = ctrl.directory.value;
      final allEntries = dir.entries;
      final query = _searchQuery.value;
      final entries = NeoFileTransferHelper.filterEntries(allEntries, query);
      final inSelectMode = selectMode.value != SelectMode.none &&
          selectMode.value.eq(showLocal);
      final selectedList = ctrl.selectedItems.items;

      if (dir.path.isEmpty && allEntries.isEmpty) {
        return const Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: NeoGlassColors.accent,
            ),
          ),
        );
      }

      if (entries.isEmpty) {
        return RefreshIndicator(
          color: NeoGlassColors.accent,
          onRefresh: () => ctrl.refresh(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
            children: [_buildEmptyStateCard(context, query)],
          ),
        );
      }

      return RefreshIndicator(
        color: NeoGlassColors.accent,
        onRefresh: () => ctrl.refresh(),
        child: ListView(
          controller: _listScrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            NeoGlassCard(
              padding: EdgeInsets.zero,
              borderRadius: 20,
              child: ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: entries.length,
                separatorBuilder: (_, __) => Divider(
                  height: 1,
                  indent: 66,
                  endIndent: 14,
                  color: NeoGlassColors.glassHairline(context),
                ),
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final selected = inSelectMode && selectedList.contains(entry);
                  return _buildFileRow(
                    context: context,
                    entry: entry,
                    isLocal: showLocal,
                    inSelectMode: inSelectMode,
                    selected: selected,
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 8),
              child: Text(
                query.isNotEmpty
                    ? '匹配 ${entries.length} / 共 ${allEntries.length} 项'
                    : '共 ${allEntries.length} 项 · 点击文件可操作，长按可多选',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  color: NeoGlassColors.mutedText(context),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildEmptyStateCard(BuildContext context, String query) {
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final isAndroidWorkspace = showLocal &&
        isAndroid &&
        !AndroidDocuments.isPath(currentDir.path);

    return NeoGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: NeoGlassColors.accentSoft,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(
              query.isNotEmpty
                  ? Icons.search_off_rounded
                  : Icons.folder_open_rounded,
              size: 28,
              color: NeoGlassColors.accent,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            query.isNotEmpty
                ? '没有找到匹配「$query」的文件'
                : (isAndroidWorkspace
                    ? 'NeoDesk 存储目录暂时为空'
                    : '当前文件夹为空'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            query.isNotEmpty
                ? '试试其他关键词，或清除搜索查看全部文件'
                : (isAndroidWorkspace
                    ? '你可以授权访问手机里的 Download / Documents 文件夹，或直接点击下方按钮从手机相册/文件中选择发送给电脑。'
                    : '可以使用下方按钮直接从手机发送照片或文件到此目录。'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: subtle, height: 1.45),
          ),
          const SizedBox(height: 16),
          if (query.isNotEmpty)
            NeoGlassButton(
              label: '清除搜索',
              primary: false,
              compact: true,
              onPressed: () {
                _searchController.clear();
                _searchQuery.value = '';
              },
            )
          else if (isAndroidWorkspace)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                NeoGlassButton(
                  label: '授权手机文件夹',
                  icon: Icons.folder_open_rounded,
                  compact: true,
                  onPressed: () => _changeLocalStorage(workspace: false),
                ),
                NeoGlassButton(
                  label: '选文件发给电脑',
                  icon: Icons.upload_rounded,
                  primary: false,
                  compact: true,
                  onPressed: _quickSendFilesToRemote,
                ),
              ],
            )
          else
            NeoGlassButton(
              label: '新建文件夹',
              icon: Icons.create_new_folder_outlined,
              primary: false,
              compact: true,
              onPressed: _showCreateFolderDialog,
            ),
        ],
      ),
    );
  }

  Widget _buildFileRow({
    required BuildContext context,
    required Entry entry,
    required bool isLocal,
    required bool inSelectMode,
    required bool selected,
  }) {
    final ink = NeoGlassColors.primaryText(context);
    final muted = NeoGlassColors.mutedText(context);
    final sizeStr =
        entry.isFile ? readableFileSize(entry.size.toDouble()) : '';
    final timeStr = entry.isDrive
        ? ''
        : NeoFileTransferHelper.formatModifiedTime(entry.modifiedTime);
    final subtitleParts = <String>[
      if (entry.isDrive) '本地磁盘',
      if (entry.isDirectory) '文件夹',
      if (timeStr.isNotEmpty) timeStr,
      if (sizeStr.isNotEmpty) sizeStr,
    ];

    void toggleSelection() {
      if (entry.isDrive) return;
      final sel = currentFileController.selectedItems;
      if (selected) {
        sel.remove(entry);
      } else {
        sel.add(entry);
      }
      setState(() {});
    }

    return Material(
      color: selected
          ? NeoGlassColors.accentSoft.withOpacity(0.55)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          if (inSelectMode) {
            toggleSelection();
            return;
          }
          if (entry.isDirectory || entry.isDrive) {
            _searchController.clear();
            _searchQuery.value = '';
            currentFileController.openDirectory(entry.path);
          } else {
            _showEntryActionSheet(entry, isLocal: isLocal);
          }
        },
        onLongPress: entry.isDrive
            ? null
            : () {
                HapticFeedback.mediumImpact();
                if (inSelectMode) {
                  toggleSelection();
                } else {
                  _enterSelectModeWith(entry, isLocal: isLocal);
                }
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              if (inSelectMode && !entry.isDrive)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: selected
                          ? NeoGlassColors.accent
                          : Colors.transparent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected
                            ? NeoGlassColors.accent
                            : NeoGlassColors.mutedText(context),
                        width: 1.8,
                      ),
                    ),
                    child: selected
                        ? const Icon(Icons.check_rounded,
                            size: 15, color: Colors.white)
                        : null,
                  ),
                ),
              NeoFileIconBadge(entry: entry, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                        color: ink,
                      ),
                    ),
                    if (subtitleParts.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitleParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ],
                ),
              ),
              if (!inSelectMode && !entry.isDrive) ...[
                const SizedBox(width: 8),
                Tooltip(
                  message: isLocal ? '发送到电脑' : '下载到手机',
                  child: Material(
                    color: NeoGlassColors.accentSoft,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _transferEntriesImmediately(
                        [entry],
                        fromLocal: isLocal,
                      ),
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(
                          isLocal
                              ? Icons.upload_rounded
                              : Icons.download_rounded,
                          size: 18,
                          color: NeoGlassColors.accent,
                        ),
                      ),
                    ),
                  ),
                ),
                if (entry.isDirectory)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: muted,
                    ),
                  ),
              ] else if (!inSelectMode && entry.isDrive)
                Icon(Icons.chevron_right_rounded, size: 20, color: muted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomRegion(BuildContext context) {
    return Obx(() {
      final selectedItems = getActiveSelectedItems();
      final isSelecting = selectMode.value != SelectMode.none;
      final jobs = model.jobController.jobTable;
      final summary = NeoTransferSummary.fromJobs(jobs);

      if (isSelecting) {
        return _buildMultiSelectBottomBar(context, selectedItems);
      }

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (summary.hasJobs && !_transferBannerDismissed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: _buildLiveTransferPill(context, summary),
            ),
          _buildQuickSendBottomBar(context),
        ],
      );
    });
  }

  Widget _buildLiveTransferPill(
      BuildContext context, NeoTransferSummary summary) {
    final job = summary.currentJob;
    if (job == null) return const SizedBox.shrink();

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final subtle = NeoGlassColors.secondaryText(context);
    final isActive =
        job.state == JobState.inProgress || job.state == JobState.none;
    final isError = job.state == JobState.error;
    final pct = job.percent.isFinite ? job.percent.clamp(0.0, 1.0) : 0.0;

    final statusTitle = isError
        ? '传输失败：${job.err.isNotEmpty ? job.err : job.fileName}'
        : (isActive
            ? '${job.isRemoteToLocal ? '正在下载' : '正在发送'}：${job.fileName}'
            : '已完成 ${summary.doneCount} 项传输 · 点击查看');

    final statusSub = isActive
        ? [
            if (job.totalSize > 0) '${(pct * 100).round()}%',
            if (job.speed > 0) '${readableFileSize(job.speed)}/s',
            if (summary.activeCount > 1) '队列共 ${summary.activeCount} 项',
          ].join(' · ')
        : (isError ? '点击查看详细错误' : '可在任务列表查看或另存到手机目录');

    return Material(
      color: isDark ? const Color(0xFF1A202E) : Colors.white,
      borderRadius: BorderRadius.circular(18),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _showTransferQueueSheet,
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: isError
                  ? NeoGlassColors.danger.withOpacity(0.28)
                  : NeoGlassColors.glassBorder(context),
            ),
            borderRadius: BorderRadius.circular(18),
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(
                    isError
                        ? Icons.error_outline_rounded
                        : (isActive
                            ? (job.isRemoteToLocal
                                ? Icons.downloading_rounded
                                : Icons.cloud_upload_outlined)
                            : Icons.check_circle_rounded),
                    size: 20,
                    color: isError
                        ? NeoGlassColors.danger
                        : (isActive
                            ? NeoGlassColors.accent
                            : NeoGlassColors.success),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          statusTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: isError ? NeoGlassColors.danger : ink,
                          ),
                        ),
                        if (statusSub.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            statusSub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, color: subtle),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: isActive ? '展开队列' : '收起',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      isActive
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.close_rounded,
                      size: 20,
                      color: subtle,
                    ),
                    onPressed: () {
                      if (isActive) {
                        _showTransferQueueSheet();
                      } else {
                        setState(() => _transferBannerDismissed = true);
                      }
                    },
                  ),
                ],
              ),
              if (isActive) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: job.totalSize > 0 ? pct : null,
                    minHeight: 4,
                    backgroundColor: isDark
                        ? Colors.white.withOpacity(0.08)
                        : const Color(0xFFECEEF2),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      NeoGlassColors.accent,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickSendBottomBar(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171C27) : Colors.white,
        border: Border(
          top: BorderSide(
            color: NeoGlassColors.glassHairline(context),
            width: 0.7,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: NeoGlassButton(
                  label: _quickSending ? '准备中…' : '发照片 / 视频',
                  icon: Icons.photo_library_outlined,
                  primary: false,
                  compact: true,
                  onPressed: _quickSending ? null : _quickSendMediaToRemote,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: NeoGlassButton(
                  label: _quickSending ? '准备中…' : '发手机文件',
                  icon: Icons.upload_file_rounded,
                  primary: true,
                  compact: true,
                  onPressed: _quickSending ? null : _quickSendFilesToRemote,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMultiSelectBottomBar(
      BuildContext context, SelectedItems? selectedItems) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = NeoGlassColors.primaryText(context);
    final count = selectedItems?.items.length ?? 0;
    final onSameSide = selectMode.value.eq(showLocal);
    final selectableEntries = currentDir.entries
        .where((e) => !e.isDrive)
        .toList(growable: false);
    final allSelected = onSameSide &&
        selectableEntries.isNotEmpty &&
        count == selectableEntries.length;

    final canExportAndroid = isAndroid &&
        onSameSide &&
        showLocal &&
        !AndroidDocuments.isPath(currentDir.path) &&
        count > 0;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF171C27) : Colors.white,
        border: Border(
          top: BorderSide(
            color: NeoGlassColors.glassHairline(context),
            width: 0.7,
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    onSameSide
                        ? '已选择 $count 项'
                        : '已选 $count 项 · 请选择目标目录',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: ink,
                    ),
                  ),
                  const Spacer(),
                  if (onSameSide && selectableEntries.isNotEmpty)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () {
                        if (allSelected) {
                          currentFileController.selectedItems.clear();
                        } else {
                          currentFileController.selectedItems
                              .selectAll(selectableEntries);
                        }
                        setState(() {});
                      },
                      child: Text(
                        allSelected ? '取消全选' : '全选',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  const SizedBox(width: 6),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: _exitSelectMode,
                    child: Text(
                      '取消',
                      style: TextStyle(
                        fontSize: 13,
                        color: NeoGlassColors.secondaryText(context),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (onSameSide)
                Row(
                  children: [
                    Expanded(
                      child: NeoGlassButton(
                        label: showLocal
                            ? '发送到电脑${count > 0 ? ' ($count)' : ''}'
                            : '下载到手机${count > 0 ? ' ($count)' : ''}',
                        icon: showLocal
                            ? Icons.upload_rounded
                            : Icons.download_rounded,
                        compact: true,
                        onPressed: count == 0 || selectedItems == null
                            ? null
                            : () {
                                final entries =
                                    selectedItems.items.toList(growable: false);
                                _exitSelectMode();
                                _transferEntriesImmediately(
                                  entries,
                                  fromLocal: showLocal,
                                );
                              },
                      ),
                    ),
                    const SizedBox(width: 8),
                    NeoIconButton(
                      tooltip: '改选目标目录',
                      icon: Icons.drive_file_move_outlined,
                      size: 38,
                      onPressed: count == 0
                          ? null
                          : () => _switchTab(!showLocal),
                    ),
                    if (canExportAndroid) ...[
                      const SizedBox(width: 8),
                      NeoIconButton(
                        tooltip: '另存到手机目录',
                        icon: Icons.save_alt_rounded,
                        size: 38,
                        onPressed: () {
                          final sel = selectedItems!;
                          if (sel.items.length == 1 && sel.items.single.isFile) {
                            _exportFilePath(sel.items.single.path);
                          } else {
                            _exportItems(sel);
                          }
                        },
                      ),
                    ],
                    const SizedBox(width: 8),
                    NeoIconButton(
                      tooltip: '删除所选',
                      icon: Icons.delete_outline_rounded,
                      iconColor: NeoGlassColors.danger,
                      size: 38,
                      onPressed: count == 0 || selectedItems == null
                          ? null
                          : () async {
                              await currentFileController
                                  .removeAction(selectedItems);
                              _exitSelectMode();
                            },
                    ),
                  ],
                )
              else
                Row(
                  children: [
                    NeoGlassButton(
                      label: '返回已选',
                      primary: false,
                      compact: true,
                      onPressed: () => _switchTab(!showLocal),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: NeoGlassButton(
                        label: '传输到此目录 ($count)',
                        icon: Icons.check_rounded,
                        compact: true,
                        onPressed: count == 0 || selectedItems == null
                            ? null
                            : () {
                                final targetData =
                                    DirectoryData(currentDir, currentOptions);
                                final fromLocal = selectedItems.isLocal;
                                if (!_ensureTargetWritable(targetData,
                                    isToRemote: fromLocal)) {
                                  return;
                                }
                                final otherSide = showLocal
                                    ? model.remoteController
                                    : model.localController;
                                final batch = SelectedItems(isLocal: fromLocal);
                                for (final e in selectedItems.items) {
                                  batch.add(e);
                                }
                                setState(
                                    () => _transferBannerDismissed = false);
                                otherSide.sendFiles(batch, targetData);
                                _exitSelectMode();
                                showToast('已开始传输 $count 项到当前目录');
                              },
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BreadSegment {
  final String label;
  final VoidCallback onTap;

  const _BreadSegment({required this.label, required this.onTap});
}

/// Preserved bottom sheet widget kept for backwards compatibility with existing
/// widget tests (`flutter/test/file_manager_bottom_sheet_test.dart`).
class BottomSheetBody extends StatelessWidget {
  BottomSheetBody(
      {required this.leading,
      required this.title,
      required this.text,
      this.onCanceled,
      this.actions});

  final Widget leading;
  final String title;
  final String text;
  final VoidCallback? onCanceled;
  final List<IconButton>? actions;

  @override
  BottomSheet build(BuildContext context) {
    // ignore: no_leading_underscores_for_local_identifiers
    final _actions = actions ?? [];
    return BottomSheet(
      builder: (BuildContext context) {
        final mediaQuery = MediaQuery.of(context);
        final view = View.maybeOf(context);
        final viewBottomPadding = view != null && view.devicePixelRatio > 0
            ? view.padding.bottom / view.devicePixelRatio
            : 0.0;
        final bottomInset = mediaQuery.padding.bottom > viewBottomPadding
            ? mediaQuery.padding.bottom
            : viewBottomPadding;
        return Container(
            decoration: BoxDecoration(
                color: MyTheme.accent50,
                borderRadius: BorderRadius.vertical(top: Radius.circular(10))),
            child: SafeArea(
              top: false,
              minimum: EdgeInsets.only(bottom: bottomInset),
              child: Container(
                height: 65,
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.symmetric(horizontal: 15),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          leading,
                          SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 18)),
                                Text(text,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 14))
                              ],
                            ),
                          )
                        ],
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ..._actions,
                        IconButton(
                          icon: Icon(Icons.cancel_outlined),
                          onPressed: onCanceled,
                        ),
                      ],
                    )
                  ],
                ),
              ),
            ));
      },
      onClosing: () {},
      enableDrag: false,
    );
  }
}
