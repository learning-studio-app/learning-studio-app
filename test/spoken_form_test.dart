import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:learning_studio/voice/spoken_form.dart';

void main() {
  // One entry per example in the UX §6.6.6 table.
  const table = <String, List<String>>{
    '**Pytrees & tree_map**': ['Pytrees and tree map'],
    '*column*': ['column'],
    '# Heading': ['Heading'],
    '- one\n- two': ['one', 'two'],
    '1. first\n2. second': ['first', 'second'],
    '[The Jacobian matrix](https://en.wikipedia.org/wiki/Jacobian_(x))': [
      'The Jacobian matrix',
    ],
    'See https://jax.dev/a_b.': ['See a link on screen.'],
    '```python\nx = 1\n```\n\n```\ny\n```': ['See the code on screen.'],
    '`jax.jit`': ['jax dot jit'],
    '`tree_map`': ['tree map'],
    '`count_params(tree)`': ['count params of tree'],
    '`jax.vjp(fun, *primals, has_aux=False)`': ['the code on screen'],
    '| Op | Passes |\n|---|---|\n| jvp | n |\n| vjp | m |': [
      'There is a table on screen: Op, Passes, 2 rows.',
    ],
    '10⁹': ['ten to the nine'],
    'x²': ['x squared'],
    'ℝⁿ → ℝᵐ': ['R n to R m'],
    'J·v': ['J times v'],
    '6·N·D': ['6 times N times D'],
    'm×n': ['m by n'],
    '≈': ['is about'],
    'a ≤ b': ['a at most b'],
    'a ≥ b': ['a at least b'],
    'a ≠ b': ['a is not b'],
    'uᵀ·J': ['u transpose times J'],
    'Jᵢⱼ': ['J i j'],
    '∂fᵢ/∂xⱼ': ['d f i by d x j'],
    'O(m·n)': ['order m times n'],
    r'$x^2$': ['x squared'],
    r'$\frac{a}{b}$': ['a over b'],
    r'$\sum_i x_i$': ['the sum over i of x i'],
    r'$\int_0^1 f$': ['the formula on screen'],
    r'$a+b+c+d+e+f+g$': ['the formula on screen'],
    '∇L(θ) = 0': ['the formula on screen'],
    'a + b + c + d + e + f + g': ['the formula on screen'],
    'L01': ['lesson 1'],
    'L01.S09': ['step 9'],
    '7B': ['7 billion'],
    '112 GB': ['112 gigabytes'],
    '3.35 TFLOP/s': ['3.35 teraflops per second'],
    'Check L01.Q02 math.jacobian_matrix from the course': ['Check'],
    '1,240 in · 182 out tokens': [],
  };

  for (final MapEntry(key: md, value: spoken) in table.entries) {
    test(md.replaceAll('\n', ' / '), () => expect(spokenForm(md), spoken));
  }

  test('sentences split on stops and line breaks, not inside them', () {
    expect(
      spokenForm(
        'It runs at 3.35 TFLOP/s, e.g. on one chip. Why? Look: here!\nNext '
        'line, i.e. this one vs. that. Dense, sparse, etc. and more.',
      ),
      [
        'It runs at 3.35 teraflops per second, e.g. on one chip.',
        'Why?',
        'Look:',
        'here!',
        'Next line, i.e. this one vs. that.',
        'Dense, sparse, etc. and more.',
      ],
    );
  });

  test('a formula keeps the sentence around it', () {
    expect(spokenForm('Forward mode gives J·v, one column (m×n).'), [
      'Forward mode gives J times v, one column (m by n).',
    ]);
    expect(spokenForm('parameters → bytes - then stop'), [
      'parameters to bytes - then stop',
    ]);
    expect(spokenForm('A · Jacobians, then B · Memory.'), [
      'A, Jacobians, then B, Memory.',
    ]);
    expect(spokenForm(r'It costs $5 and $10.'), [r'It costs $5 and $10.']);
    expect(spokenForm('The checkpoint is 8× bigger.'), [
      'The checkpoint is 8 times bigger.',
    ]);
  });

  test('nothing in the course is read out as markup', () {
    final strings = <String>[];
    void walk(Object? v, [String key = '']) {
      if (v is Map) {
        v.forEach((k, child) => walk(child, '$k'));
      } else if (v is List) {
        for (final child in v) {
          walk(child, key);
        }
      } else if (v is String && key.endsWith('_md')) {
        strings.add(v);
      }
    }

    walk(
      jsonDecode(
        File('../course-llm-research-engineer/lectures/L01.json')
            .readAsStringSync(),
      ),
    );
    expect(strings, isNotEmpty);
    for (final md in strings) {
      for (final sentence in spokenForm(md)) {
        expect(
          sentence,
          isNot(matches(RegExp('[`*\u0001\u0002·×ᵀ²ᵢⱼ∂ℝ]|https?:'))),
          reason: md,
        );
      }
    }
  });
}
