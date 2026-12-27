import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/network/supabase_provider.dart';
import '../../../../services/image_service.dart';
import '../../domain/entities/imported_course_entity.dart';
import '../providers/krs_import_dependencies.dart';
import '../providers/krs_import_state.dart';
import '../widgets/krs_row_editor.dart';

/// Scans a KRS photo and imports the reviewed courses + schedules.
final class KrsImportPage extends ConsumerStatefulWidget {
  const KrsImportPage({super.key});

  @override
  ConsumerState<KrsImportPage> createState() => _KrsImportPageState();
}

final class _KrsImportPageState extends ConsumerState<KrsImportPage> {
  final _imageService = ImageService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(krsImportControllerProvider.notifier).reset();
      }
    });
  }

  Future<void> _pickPhoto({required bool fromCamera}) async {
    final file = await _imageService.pickKrsPhoto(fromCamera: fromCamera);
    if (file == null || !mounted) {
      return;
    }
    await ref.read(krsImportControllerProvider.notifier).scanImage(file);
  }

  Future<void> _importSelected() async {
    final controller = ref.read(krsImportControllerProvider.notifier);
    final success = await controller.importSelected();
    if (!mounted) {
      return;
    }
    if (success) {
      final state = ref.read(krsImportControllerProvider);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(switch ((
              state.importedCourses,
              state.importedSchedules,
            )) {
              (0, 0) => 'Mata kuliah dan jadwal pilihan sudah tersimpan.',
              (0, final schedules) => 'Berhasil menambahkan $schedules jadwal.',
              (final courses, 0) => 'Berhasil impor $courses mata kuliah.',
              (final courses, final schedules) =>
                'Berhasil impor $courses mata kuliah dan $schedules jadwal.',
            }),
          ),
        );
      context.pop(true);
    }
  }

  Future<void> _editRow(int index, ImportedCourseEntity course) async {
    final edited = await editKrsRow(context, course);
    if (mounted && edited != null) {
      ref.read(krsImportControllerProvider.notifier).updateRow(index, edited);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(krsImportControllerProvider);
    final aiConfigured = ref.watch(environmentConfigProvider).isAiConfigured;

    return Scaffold(
      appBar: AppBar(title: const Text('Impor dari Foto')),
      body: SafeArea(
        child: switch ((state.status, state.rows.isNotEmpty)) {
          (KrsImportStatus.scanning, _) => const _ProgressBody(
            message: 'Membaca foto dengan AI…',
          ),
          (KrsImportStatus.importing, _) => const _ProgressBody(
            message: 'Menyimpan mata kuliah…',
          ),
          (KrsImportStatus.review, _) ||
          (KrsImportStatus.failure, true) => _ReviewBody(
            state: state,
            onToggle: (index) =>
                ref.read(krsImportControllerProvider.notifier).toggleRow(index),
            onEdit: (index) => _editRow(index, state.rows[index].course),
            onImport: _importSelected,
            onRetake: () =>
                ref.read(krsImportControllerProvider.notifier).reset(),
          ),
          (KrsImportStatus.failure, false) => _FailureBody(
            message: state.errorMessage ?? 'Terjadi kesalahan.',
            onRetry: () =>
                ref.read(krsImportControllerProvider.notifier).reset(),
          ),
          (KrsImportStatus.idle, _) => _PickBody(
            aiConfigured: aiConfigured,
            onCamera: () => _pickPhoto(fromCamera: true),
            onGallery: () => _pickPhoto(fromCamera: false),
          ),
        },
      ),
    );
  }
}

final class _PickBody extends StatelessWidget {
  const _PickBody({
    required this.aiConfigured,
    required this.onCamera,
    required this.onGallery,
  });

  final bool aiConfigured;
  final VoidCallback onCamera;
  final VoidCallback onGallery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.document_scanner_outlined,
              size: 72,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              'Impor mata kuliah dari foto KRS',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'Foto tabel KRS/jadwal kuliah Anda, lalu AI akan mengisi '
              'mata kuliah dan jadwal kelas secara otomatis. '
              'Anda bisa meninjau hasilnya sebelum disimpan.',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            if (!aiConfigured)
              Card(
                color: theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Fitur AI belum bisa dipakai karena Supabase belum diatur.\n\n'
                    'Isi SUPABASE_URL dan SUPABASE_ANON_KEY di file .env, lalu build '
                    'ulang aplikasi. Key Gemini disimpan di server, bukan di aplikasi.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              )
            else ...[
              FilledButton.icon(
                key: const ValueKey('krs-import-camera'),
                onPressed: onCamera,
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Ambil foto'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const ValueKey('krs-import-gallery'),
                onPressed: onGallery,
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Pilih dari galeri'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

final class _ProgressBody extends StatelessWidget {
  const _ProgressBody({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(message, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
    );
  }
}

final class _FailureBody extends StatelessWidget {
  const _FailureBody({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 56, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('Coba lagi')),
          ],
        ),
      ),
    );
  }
}

final class _ReviewBody extends StatelessWidget {
  const _ReviewBody({
    required this.state,
    required this.onToggle,
    required this.onEdit,
    required this.onImport,
    required this.onRetake,
  });

  final KrsImportState state;
  final ValueChanged<int> onToggle;
  final ValueChanged<int> onEdit;
  final VoidCallback onImport;
  final VoidCallback onRetake;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(
            'Ditemukan ${state.rows.length} mata kuliah. '
            'Koreksi hasil dan centang yang ingin diimpor. '
            'Untuk mata kuliah yang sudah ada, hanya jadwal baru yang ditambahkan.',
            style: theme.textTheme.bodyMedium,
          ),
        ),
        if (state.errorMessage case final String pesan)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              pesan,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: state.rows.length,
            itemBuilder: (context, index) {
              final row = state.rows[index];
              return _CourseRowCard(
                row: row,
                onChanged: () => onToggle(index),
                onEdit: () => onEdit(index),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: 8,
              overflowSpacing: 8,
              overflowAlignment: OverflowBarAlignment.end,
              children: [
                TextButton(
                  onPressed: onRetake,
                  child: const Text('Pilih foto lain'),
                ),
                FilledButton.icon(
                  key: const ValueKey('krs-import-save'),
                  onPressed: state.selectedCount == 0 ? null : onImport,
                  icon: const Icon(Icons.download_done),
                  label: Text(
                    state.errorMessage != null
                        ? 'Coba simpan lagi'
                        : 'Impor ${state.selectedCount}',
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

final class _CourseRowCard extends StatelessWidget {
  const _CourseRowCard({
    required this.row,
    required this.onChanged,
    required this.onEdit,
  });

  final KrsImportRow row;
  final VoidCallback onChanged;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final course = row.course;
    final details = <String>[
      if (course.code != null) course.code!,
      if (course.credits != null) '${course.credits} SKS',
      if (course.lecturer != null) course.lecturer!,
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckboxListTile(
            value: row.selected,
            onChanged: (_) => onChanged(),
            controlAffinity: ListTileControlAffinity.leading,
            title: Row(
              children: [
                Expanded(child: Text(course.name)),
                if (row.isDuplicate)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Chip(
                      label: const Text('Sudah ada'),
                      labelStyle: theme.textTheme.labelSmall,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (details.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(details.join(' • ')),
                  ),
                if (course.meetings.isEmpty)
                  const Text('Jadwal belum terbaca')
                else
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final meeting in course.meetings)
                          Chip(
                            avatar: const Icon(Icons.schedule, size: 16),
                            label: Text(_meetingLabel(meeting)),
                            labelStyle: theme.textTheme.labelSmall,
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8, bottom: 4),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Koreksi'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _meetingLabel(ImportedMeetingEntity meeting) {
    final day = krsDayNames[meeting.dayOfWeek] ?? 'Hari ${meeting.dayOfWeek}';
    final room = meeting.room == null ? '' : ' • ${meeting.room}';
    return '$day ${meeting.startTime}–${meeting.endTime}$room';
  }
}
