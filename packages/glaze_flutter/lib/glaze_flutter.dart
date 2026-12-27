/// High-performance Flutter widgets, themes, controllers, and selection
/// adapters for `glaze`.
///
/// Low-level `RenderGlaze*` render objects are exported separately from
/// `package:glaze_flutter/rendering.dart`.
library;

export 'package:glaze/glaze.dart';

export 'src/controller/glaze_editing_controller.dart' hide typingStateOf;
export 'src/controller/glaze_isolate.dart';
export 'src/controller/glaze_search_controller.dart' hide refreshInBuild;
export 'src/controller/glaze_stream_controller.dart';
export 'src/diff/glaze_diff.dart';
export 'src/editing/bracket_match.dart';
export 'src/editing/line_commands.dart';
export 'src/editing/typing_formatter.dart';
export 'src/rendering/glaze_gutter.dart' hide RenderGlazeGutter;
export 'src/rendering/glaze_horizontal_shift.dart'
    hide RenderGlazeHorizontalShift;
export 'src/selection/glaze_selectable_line.dart'
    hide RenderGlazeSelectableLine;
export 'src/selection/glaze_selection_controller.dart';
export 'src/selection/glaze_selection_scope.dart';
export 'src/selection/glaze_virtual_selectable.dart'
    hide RenderGlazeVirtualSelectable;
export 'src/span/language_spec.dart';
export 'src/span/line_overlay.dart';
export 'src/span/span_builder.dart';
export 'src/theme/bracket_palette.dart';
export 'src/theme/glaze_theme.dart';
export 'src/theme/glaze_theme_data.dart';
export 'src/theme/presets.dart';
export 'src/theme/sub_themes.dart';
export 'src/theme/theme_ansi.dart';
export 'src/theme/theme_css.dart';
export 'src/theme/token_styles.dart';
export 'src/theme/vscode_theme.dart' show parseVsCodeTheme;
export 'src/widgets/glaze_code_block.dart';
export 'src/widgets/glaze_code_field_shell.dart';
export 'src/widgets/glaze_code_view.dart';
export 'src/widgets/glaze_code_view_controller.dart';
export 'src/widgets/glaze_line.dart';
export 'src/widgets/glaze_line_decoration.dart';
export 'src/widgets/glaze_text.dart';
export 'src/widgets/glaze_text_field_settings.dart';
export 'src/widgets/glaze_token.dart';
export 'src/widgets/sliver_glaze_code.dart';
