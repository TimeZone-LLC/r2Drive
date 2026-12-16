import 'package:arcane_jaspr/stylesheets/stylesheet.dart';
import 'package:arcane_jaspr_shadcn/arcane_jaspr_shadcn.dart';
import 'package:arcane_jaspr_win95/arcane_jaspr_win95.dart';
import 'package:arcane_jaspr_neubrutalism/arcane_jaspr_neubrutalism.dart';

final themes = <String, Map<String, ArcaneStylesheet>>{
  'Shad': {
    for (final tone in ShadcnTheme.values)
      tone.name: ShadcnStylesheet(theme: tone),
  },
  'Retro': {
    for (final tone in Win95Theme.values)
      tone.name: Win95Stylesheet(theme: tone),
  },
  'Comic': {
    for (final tone in [
      NeubrutalismTheme.red,
      ...NeubrutalismTheme.values.where(
        (tone) => tone != NeubrutalismTheme.red,
      ),
    ])
      tone.name: NeubrutalismStylesheet(
        variant: NeubrutalismVariant.neuComic,
        theme: tone,
      ),
  },
};
