import 'package:flutter/material.dart';

import '../../domain/entities/imported_course_entity.dart';

const krsDayNames = <int, String>{
  1: 'Senin',
  2: 'Selasa',
  3: 'Rabu',
  4: 'Kamis',
  5: 'Jumat',
  6: 'Sabtu',
  7: 'Minggu',
};

Future<ImportedCourseEntity?> editKrsRow(
  BuildContext context,
  ImportedCourseEntity course,
) => showModalBottomSheet<ImportedCourseEntity>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _KrsRowEditor(course: course),
);

class _KrsRowEditor extends StatefulWidget {
  const _KrsRowEditor({required this.course});

  final ImportedCourseEntity course;

  @override
  State<_KrsRowEditor> createState() => _KrsRowEditorState();
}

class _KrsRowEditorState extends State<_KrsRowEditor> {
  final _form = GlobalKey<FormState>();
  late String _name = widget.course.name;
  late String _code = widget.course.code ?? '';
  late String _credits = widget.course.credits?.toString() ?? '';
  late String _lecturer = widget.course.lecturer ?? '';
  late final _meetings = [
    for (final meeting in widget.course.meetings) _MeetingDraft.from(meeting),
  ];

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.of(context).pop(
      ImportedCourseEntity(
        name: _name.trim(),
        code: _optional(_code),
        credits: int.tryParse(_credits.trim()),
        lecturer: _optional(_lecturer),
        meetings: [
          for (final meeting in _meetings)
            ImportedMeetingEntity(
              dayOfWeek: meeting.day,
              startTime: _time(meeting.start)!,
              endTime: _time(meeting.end)!,
              room: _optional(meeting.room),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Text(
                  'Koreksi hasil KRS',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                TextFormField(
                  initialValue: _name,
                  decoration: const InputDecoration(
                    labelText: 'Nama mata kuliah',
                  ),
                  onChanged: (value) => _name = value,
                  validator: (value) =>
                      (value ?? '').trim().isEmpty ? 'Nama wajib diisi.' : null,
                ),
                TextFormField(
                  initialValue: _code,
                  decoration: const InputDecoration(
                    labelText: 'Kode mata kuliah',
                  ),
                  onChanged: (value) => _code = value,
                ),
                TextFormField(
                  initialValue: _credits,
                  decoration: const InputDecoration(labelText: 'SKS'),
                  keyboardType: TextInputType.number,
                  onChanged: (value) => _credits = value,
                  validator: (value) {
                    final text = value?.trim() ?? '';
                    final credits = int.tryParse(text);
                    return text.isEmpty ||
                            (credits != null && credits >= 1 && credits <= 6)
                        ? null
                        : 'Masukkan angka 1–6.';
                  },
                ),
                TextFormField(
                  initialValue: _lecturer,
                  decoration: const InputDecoration(labelText: 'Dosen'),
                  onChanged: (value) => _lecturer = value,
                ),
                for (final (index, meeting) in _meetings.indexed)
                  Padding(
                    key: ObjectKey(meeting),
                    padding: const EdgeInsets.only(top: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text('Jadwal ${index + 1}')),
                            IconButton(
                              tooltip: 'Hapus jadwal ${index + 1}',
                              onPressed: () =>
                                  setState(() => _meetings.removeAt(index)),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ],
                        ),
                        DropdownButtonFormField<int>(
                          initialValue: meeting.day,
                          decoration: const InputDecoration(labelText: 'Hari'),
                          items: [
                            for (final day in krsDayNames.entries)
                              DropdownMenuItem(
                                value: day.key,
                                child: Text(day.value),
                              ),
                          ],
                          onChanged: (day) {
                            if (day != null) meeting.day = day;
                          },
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                initialValue: meeting.start,
                                decoration: const InputDecoration(
                                  labelText: 'Jam mulai',
                                  hintText: '08:00',
                                ),
                                keyboardType: TextInputType.datetime,
                                onChanged: (value) => meeting.start = value,
                                validator: (value) => _time(value ?? '') == null
                                    ? 'Gunakan HH:mm.'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                initialValue: meeting.end,
                                decoration: const InputDecoration(
                                  labelText: 'Jam selesai',
                                  hintText: '09:30',
                                ),
                                keyboardType: TextInputType.datetime,
                                onChanged: (value) => meeting.end = value,
                                validator: (value) {
                                  final end = _time(value ?? '');
                                  if (end == null) return 'Gunakan HH:mm.';
                                  final start = _time(meeting.start);
                                  return start != null &&
                                          end.compareTo(start) <= 0
                                      ? 'Harus setelah jam mulai.'
                                      : null;
                                },
                              ),
                            ),
                          ],
                        ),
                        TextFormField(
                          initialValue: meeting.room,
                          decoration: const InputDecoration(labelText: 'Ruang'),
                          onChanged: (value) => meeting.room = value,
                        ),
                      ],
                    ),
                  ),
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _meetings.add(_MeetingDraft())),
                  icon: const Icon(Icons.add),
                  label: const Text('Tambah jadwal'),
                ),
                FilledButton(
                  onPressed: _save,
                  child: const Text('Simpan koreksi'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MeetingDraft {
  _MeetingDraft({this.day = 1, this.start = '', this.end = '', this.room = ''});

  factory _MeetingDraft.from(ImportedMeetingEntity meeting) => _MeetingDraft(
    day: meeting.dayOfWeek,
    start: meeting.startTime,
    end: meeting.endTime,
    room: meeting.room ?? '',
  );

  int day;
  String start;
  String end;
  String room;
}

String? _optional(String value) => value.trim().isEmpty ? null : value.trim();

String? _time(String value) {
  final match = RegExp(
    r'^([01]?\d|2[0-3])[:.]([0-5]\d)$',
  ).firstMatch(value.trim());
  if (match == null) return null;
  return '${match[1]!.padLeft(2, '0')}:${match[2]}';
}
