import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/neo_file_transfer_widgets.dart';
import 'package:flutter_hbb/models/file_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NeoFileTypeStyle', () {
    test('classifies drives, folders, and common file extensions', () {
      final drive = Entry()
        ..entryType = 3
        ..name = 'C:';
      final folder = Entry()
        ..entryType = 1
        ..name = 'Projects';
      final photo = Entry()
        ..entryType = 4
        ..name = 'IMG_001.HEIC';
      final video = Entry()
        ..entryType = 4
        ..name = 'clip.mp4';
      final pdf = Entry()
        ..entryType = 4
        ..name = 'contract.PDF';
      final apk = Entry()
        ..entryType = 4
        ..name = 'NeoDesk.apk';
      final zip = Entry()
        ..entryType = 4
        ..name = 'backup.tar.gz';

      expect(NeoFileTypeStyle.forEntry(drive).categoryLabel, '本地磁盘');
      expect(NeoFileTypeStyle.forEntry(folder).categoryLabel, '文件夹');
      expect(NeoFileTypeStyle.forEntry(photo).categoryLabel, '图片');
      expect(NeoFileTypeStyle.forEntry(video).categoryLabel, '视频');
      expect(NeoFileTypeStyle.forEntry(pdf).categoryLabel, 'PDF');
      expect(NeoFileTypeStyle.forEntry(apk).categoryLabel, '安装包');
      expect(NeoFileTypeStyle.forEntry(zip).categoryLabel, '压缩包');
    });
  });

  group('NeoFileTransferHelper', () {
    test('rejects empty path and Windows drive root as write targets', () {
      expect(
        NeoFileTransferHelper.canWriteToTarget(
          DirectoryData(
            FileDirectory()..path = '',
            DirectoryOptions(isWindows: true),
          ),
        ),
        isFalse,
      );
      expect(
        NeoFileTransferHelper.canWriteToTarget(
          DirectoryData(
            FileDirectory()..path = '/',
            DirectoryOptions(isWindows: true),
          ),
        ),
        isFalse,
      );
      expect(
        NeoFileTransferHelper.canWriteToTarget(
          DirectoryData(
            FileDirectory()..path = 'C:\\Users\\lw\\Desktop',
            DirectoryOptions(isWindows: true),
          ),
        ),
        isTrue,
      );
      expect(
        NeoFileTransferHelper.canWriteToTarget(
          DirectoryData(
            FileDirectory()..path = '/@rustdesk/tree/abc/Download',
            DirectoryOptions(isWindows: false),
          ),
        ),
        isTrue,
      );
    });

    test('formats friendly local and remote directory labels', () {
      const ws = '/storage/emulated/0/Android/data/com.neodesk.remote/files';
      expect(
        NeoFileTransferHelper.friendlyPath(ws,
            homePath: ws, isAndroidLocal: true),
        'NeoDesk 存储',
      );
      expect(
        NeoFileTransferHelper.friendlyPath('$ws/Photos',
            homePath: ws, isAndroidLocal: true),
        'NeoDesk 存储/Photos',
      );
      expect(
        NeoFileTransferHelper.shortFolderName(
          '/@rustdesk/tree/doc1/Download/Invoices',
          isAndroidLocal: true,
        ),
        'Invoices',
      );
      expect(
        NeoFileTransferHelper.shortFolderName('/', isWindows: true),
        '此电脑',
      );
      expect(
        NeoFileTransferHelper.shortFolderName('C:\\Users\\lw\\Desktop',
            isWindows: true),
        'Desktop',
      );
    });

    test('deduplicates staging names and filters entries case-insensitively',
        () {
      final used = <String>{};
      expect(NeoFileTransferHelper.uniqueStagingName('photo.jpg', used),
          'photo.jpg');
      expect(NeoFileTransferHelper.uniqueStagingName('photo.jpg', used),
          'photo (1).jpg');
      expect(NeoFileTransferHelper.uniqueStagingName('photo.jpg', used),
          'photo (2).jpg');

      final entries = [
        Entry()..name = 'README.md',
        Entry()..name = 'NeoDesk.apk',
        Entry()..name = 'notes.txt',
      ];
      final filtered = NeoFileTransferHelper.filterEntries(entries, 'neo');
      expect(filtered.map((e) => e.name).toList(), ['NeoDesk.apk']);
    });

    test('summarizes job queue with active job priority', () {
      final doneJob = JobProgress()
        ..id = 1
        ..fileName = 'a.txt'
        ..state = JobState.done;
      final activeJob = JobProgress()
        ..id = 2
        ..fileName = 'video.mp4'
        ..state = JobState.inProgress;
      final errJob = JobProgress()
        ..id = 3
        ..fileName = 'bad.zip'
        ..state = JobState.error
        ..err = 'Permission denied';

      final summary =
          NeoTransferSummary.fromJobs([doneJob, activeJob, errJob]);
      expect(summary.totalCount, 3);
      expect(summary.activeCount, 1);
      expect(summary.doneCount, 1);
      expect(summary.errorCount, 1);
      expect(summary.currentJob?.id, 2);
    });
  });

  testWidgets('NeoTransferJobCard shows progress and concrete error details',
      (tester) async {
    final active = JobProgress()
      ..id = 10
      ..type = JobType.transfer
      ..state = JobState.inProgress
      ..fileName = 'report.pdf'
      ..totalSize = 1000
      ..finishedSize = 500
      ..speed = 2048;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NeoTransferJobCard(job: active),
      ),
    ));
    expect(find.text('report.pdf'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);

    final failed = JobProgress()
      ..id = 11
      ..type = JobType.transfer
      ..state = JobState.error
      ..fileName = 'locked.bin'
      ..err = 'Access denied';

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NeoTransferJobCard(job: failed),
      ),
    ));
    expect(find.text('locked.bin'), findsOneWidget);
    expect(find.textContaining('Access denied'), findsOneWidget);
  });
}
