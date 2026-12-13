import 'package:flutter/material.dart';

import 'file_scanner.dart';

const videoExts = {'mp4', 'mkv', 'mov', 'avi', '3gp', 'webm', 'm4v', 'ts'};
const imageExts = {'jpg', 'jpeg', 'png', 'heic', 'heif', 'webp', 'gif', 'bmp', 'dng'};
const audioExts = {'mp3', 'm4a', 'aac', 'opus', 'ogg', 'wav', 'flac', 'amr'};
const docExts = {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt', 'csv', 'odt', 'rtf', 'epub'};
const archiveExts = {'zip', 'rar', '7z', 'tar', 'gz'};
const apkExts = {'apk', 'apks', 'xapk'};

/// Accent colour for each pile in the list.
Color pileColor(String id) => switch (id) {
      'large' => const Color(0xFFE53935),
      'wa_video' || 'wa_images' || 'wa_voice' || 'wa_docs' || 'wa_audio' || 'wa_status' => const Color(0xFF43A047),
      'telegram' => const Color(0xFF039BE5),
      'old_downloads' => const Color(0xFF1E88E5),
      'apk' => const Color(0xFF7CB342),
      'screen_rec' || 'screenshots' => const Color(0xFFFB8C00),
      'old_docs' || 'archives' => const Color(0xFF6D4C41),
      'dups' => const Color(0xFF8E24AA),
      _ => const Color(0xFF546E7A),
    };

/// A pile of files that are good candidates for cleaning.
class FilePile {
  final String id;
  final String title;
  final String description;
  final IconData icon;
  final List<ScannedFile> files;

  /// Only for duplicates: each inner list is a set of identical files.
  final List<List<ScannedFile>>? groups;

  FilePile({
    required this.id,
    required this.title,
    required this.description,
    required this.icon,
    required this.files,
    this.groups,
  });

  int get bytes => files.fold(0, (s, f) => s + f.size);

  /// Space you get back. For duplicates, one copy of each stays.
  int get reclaimable {
    final g = groups;
    if (g == null) return bytes;
    return g.fold(0, (s, group) => s + group.first.size * (group.length - 1));
  }
}

List<FilePile> buildPiles(ScanResult r) {
  final now = DateTime.now().millisecondsSinceEpoch;
  const day = 86400000;
  final downloads = '${r.root}/download/'.toLowerCase();
  final piles = <FilePile>[];

  void add(String id, String title, String desc, IconData icon, bool Function(ScannedFile f, String lower) test) {
    final list = r.files.where((f) => test(f, f.path.toLowerCase())).toList()
      ..sort((a, b) => b.size.compareTo(a.size));
    if (list.isNotEmpty) {
      piles.add(FilePile(id: id, title: title, description: desc, icon: icon, files: list));
    }
  }

  add('large', 'Large files', '100 MB or bigger', Icons.sd_storage_outlined,
      (f, _) => f.size >= 100 * 1024 * 1024);
  add('wa_video', 'WhatsApp videos', 'Received and sent videos', Icons.video_library_outlined,
      (f, p) => p.contains('/whatsapp video/'));
  add('wa_images', 'WhatsApp images', 'Received and sent photos', Icons.photo_library_outlined,
      (f, p) => p.contains('/whatsapp images/'));
  add('wa_voice', 'WhatsApp voice notes', 'Old voice messages', Icons.mic_none,
      (f, p) => p.contains('/whatsapp voice notes/'));
  add('wa_docs', 'WhatsApp documents', 'PDFs and files people sent you', Icons.description_outlined,
      (f, p) => p.contains('/whatsapp documents/'));
  add('wa_audio', 'WhatsApp audio', 'Songs and audio clips', Icons.audiotrack_outlined,
      (f, p) => p.contains('/whatsapp audio/'));
  add('wa_status', 'Saved WhatsApp statuses', 'Statuses cached on your phone', Icons.donut_large,
      (f, p) => p.contains('/.statuses/'));
  add('telegram', 'Telegram files', 'Media and files downloaded by Telegram', Icons.send_outlined,
      (f, p) => p.contains('/telegram/'));
  add('old_downloads', 'Old downloads', 'In Download, untouched for 6+ months', Icons.download_outlined,
      (f, p) => p.startsWith(downloads) && now - f.modified > 180 * day);
  add('apk', 'Installer files (APK)', 'Usually for apps you already installed', Icons.android,
      (f, _) => apkExts.contains(f.ext));
  add('screen_rec', 'Screen recordings', 'Videos of your screen', Icons.videocam_outlined,
      (f, p) => p.contains('screenrecord') || p.contains('screen recording') || p.contains('screen_record'));
  add('screenshots', 'Screenshots', 'Screenshots you took', Icons.screenshot_outlined,
      (f, p) => p.contains('/screenshots/'));
  add('old_docs', 'Old documents', 'PDF, Office and text files untouched for a year', Icons.article_outlined,
      (f, _) => docExts.contains(f.ext) && now - f.modified > 365 * day);
  add('archives', 'Archives', 'ZIP, RAR and 7z files', Icons.folder_zip_outlined,
      (f, _) => archiveExts.contains(f.ext));

  if (r.duplicates.isNotEmpty) {
    piles.add(FilePile(
      id: 'dups',
      title: 'Duplicate files',
      description: 'Exact copies; one of each is kept',
      icon: Icons.copy_all_outlined,
      files: r.duplicates.expand((g) => g).toList(),
      groups: r.duplicates,
    ));
  }

  piles.sort((a, b) => b.reclaimable.compareTo(a.reclaimable));
  return piles;
}

class CategoryTotal {
  final String label;
  final Color color;
  int bytes = 0;
  int count = 0;
  CategoryTotal(this.label, this.color);
}

/// What is taking up your storage, by type.
List<CategoryTotal> categorize(ScanResult r) {
  final video = CategoryTotal('Videos', const Color(0xFFE57373));
  final image = CategoryTotal('Images', const Color(0xFF64B5F6));
  final audio = CategoryTotal('Audio', const Color(0xFFBA68C8));
  final docs = CategoryTotal('Documents', const Color(0xFFFFB74D));
  final archives = CategoryTotal('Archives', const Color(0xFFA1887F));
  final apks = CategoryTotal('APKs', const Color(0xFF81C784));
  final other = CategoryTotal('Other', const Color(0xFF90A4AE));
  for (final f in r.files) {
    final e = f.ext;
    final c = videoExts.contains(e)
        ? video
        : imageExts.contains(e)
            ? image
            : audioExts.contains(e)
                ? audio
                : docExts.contains(e)
                    ? docs
                    : archiveExts.contains(e)
                        ? archives
                        : apkExts.contains(e)
                            ? apks
                            : other;
    c.bytes += f.size;
    c.count++;
  }
  final list = [video, image, audio, docs, archives, apks, other]..removeWhere((c) => c.count == 0);
  list.sort((a, b) => b.bytes.compareTo(a.bytes));
  return list;
}
