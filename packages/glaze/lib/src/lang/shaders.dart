/// GLSL/HLSL and WGSL shader language definitions and lexers.
library;

import '../kernel/editing.dart';
import '../kernel/language.dart';
import '../kernel/word_table.dart';
import 'c_family.dart';

/// GLSL and HLSL shaders (`.glsl`, `.vert`, `.frag`, `.comp`, `.hlsl`, `.fx`):
/// C-like syntax with preprocessor directives, vector/matrix/sampler types,
/// and shader qualifiers.
const glslLanguage = Language(
  name: 'glsl',
  aliases: ['hlsl', 'vert', 'frag', 'comp', 'geom', 'tesc', 'tese'],
  extensions: [
    'glsl',
    'vert',
    'frag',
    'comp',
    'geom',
    'tesc',
    'tese',
    'vsh',
    'fsh',
    'hlsl',
    'fx',
  ],
  editing: doubleQuotedCEditing,
  lexer: _GlslLexer(),
);

/// WGSL (WebGPU Shading Language): nested block comments, `@attribute`
/// annotations, `fn`/`let`/`var`/`struct`, and scalar/vector/matrix/texture
/// types.
const wgslLanguage = Language(
  name: 'wgsl',
  extensions: ['wgsl'],
  editing: EditingData(
    lineComment: '//',
    blockComment: (open: '/*', close: '*/'),
  ),
  lexer: _WgslLexer(),
);

final _glslWords = WordTable.combine([
  (
    'attribute break buffer case centroid const continue default discard do '
            'else flat for highp if in inline inout invariant layout lowp '
            'mediump noperspective out patch precision return register sample '
            'shared smooth struct subroutine switch uniform varying while '
            'cbuffer technique pass'
        .split(' '),
    wordKeyword,
  ),
  (
    'bool bvec2 bvec3 bvec4 double dmat2 dmat3 dmat4 dvec2 dvec3 dvec4 float '
            'float2 float3 float4 float2x2 float3x3 float4x4 half int ivec2 '
            'ivec3 ivec4 int2 int3 int4 mat2 mat3 mat4 mat2x2 mat2x3 mat2x4 '
            'mat3x2 mat3x3 mat3x4 mat4x2 mat4x3 mat4x4 sampler1D sampler2D '
            'sampler3D samplerCube Texture2D uint uvec2 uvec3 uvec4 uint2 '
            'uint3 uint4 vec2 vec3 vec4 void'
        .split(' '),
    wordType,
  ),
  (const ['true', 'false'], wordConstant),
  (const ['struct'], wordIntroducer),
]);

final _wgslWords = WordTable.combine([
  (
    'alias break case const const_assert continue continuing default '
            'diagnostic else enable fn for if let loop override requires '
            'return struct switch var while'
        .split(' '),
    wordKeyword,
  ),
  (
    'array atomic bool f16 f32 i32 mat2x2 mat2x3 mat2x4 mat3x2 mat3x3 mat3x4 '
            'mat4x2 mat4x3 mat4x4 ptr sampler sampler_comparison texture_1d '
            'texture_2d texture_2d_array texture_3d texture_cube '
            'texture_depth_2d texture_storage_2d u32 vec2 vec3 vec4 vec2f '
            'vec3f vec4f vec2i vec3i vec4i vec2u vec3u vec4u'
        .split(' '),
    wordType,
  ),
  (const ['true', 'false'], wordConstant),
  (const ['struct'], wordIntroducer),
]);

final class _GlslLexer extends CFamilyLexer {
  const _GlslLexer()
    : super(
        preprocessor: true,
        lineContinuation: true,
        charLiterals: false,
      );

  @override
  WordTable get words => _glslWords;
}

final class _WgslLexer extends CFamilyLexer {
  const _WgslLexer()
    : super(
        nestedComments: true,
        annotations: true,
        charLiterals: false,
      );

  @override
  WordTable get words => _wgslWords;
}
