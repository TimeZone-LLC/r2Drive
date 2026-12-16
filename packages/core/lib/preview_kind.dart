enum PreviewKind {
  image,
  audio,
  video,
  pdf,
  text,
  other;

  bool get media => this == image || this == audio || this == video;
  bool get playable => this == audio || this == video;

  static PreviewKind of(String name) {
    final file = name.split('/').last;
    final dot = file.lastIndexOf('.');
    final ext = dot < 0 ? '' : file.substring(dot + 1).toLowerCase();
    return switch (ext) {
      'png' ||
      'jpg' ||
      'jpeg' ||
      'jfif' ||
      'webp' ||
      'gif' ||
      'bmp' ||
      'avif' ||
      'heic' ||
      'heif' ||
      'tif' ||
      'tiff' => image,
      'mp3' ||
      'm4a' ||
      'm4b' ||
      'aac' ||
      'ogg' ||
      'oga' ||
      'opus' ||
      'wav' ||
      'wave' ||
      'flac' ||
      'aif' ||
      'aiff' ||
      'wma' ||
      'alac' => audio,
      'mov' ||
      'mp4' ||
      'm4v' ||
      'mkv' ||
      'webm' ||
      'avi' ||
      'mpg' ||
      'mpeg' ||
      'ogv' ||
      'wmv' ||
      '3gp' ||
      'mts' ||
      'm2ts' => video,
      'pdf' => pdf,
      'txt' ||
      'md' ||
      'json' ||
      'log' ||
      'xml' ||
      'csv' ||
      'srt' ||
      'vtt' ||
      'yaml' ||
      'yml' ||
      'toml' ||
      'css' ||
      'js' ||
      'ts' ||
      'dart' ||
      'html' ||
      'py' ||
      'sql' => text,
      _ => other,
    };
  }
}
