// Short samples of the kinds of text that were once named wrong.

/// Name of the language and a sample of it.
const kinds = <(String, String, String)>[
  (
    'mermaid',
    'a sequence diagram',
    '''
sequenceDiagram
  autonumber
  actor User
  participant API
  User->>+API: Send request
  API-->>-User: Return 200 OK
''',
  ),
  (
    'mermaid',
    'a flowchart',
    '''
flowchart LR
  A[Start] --> B{Ready?}
  B -->|yes| C[Run]
  classDef hot fill:#f9f
''',
  ),
  (
    'dot',
    'a digraph',
    '''
digraph G {
  rankdir=LR;
  node [shape=box];
  a -> b [label="edge"];
  b -> c [color=red];
}
''',
  ),
  (
    'plantuml',
    'a sequence diagram',
    '''
@startuml
actor User
participant API
User -> API : Request
API --> User : Response
@enduml
''',
  ),
  (
    'typst',
    'a short document',
    '''
#set text(size: 12pt)
#show heading: set text(weight: "bold")
= Introduction
#let title = "glaze"
''',
  ),
  (
    'prisma',
    'a model schema',
    '''
datasource db {
  provider = "postgresql"
  url      = env("DATABASE_URL")
}
model User {
  id    Int    @id @default(autoincrement())
  email String @unique
}
''',
  ),
  (
    'kdl',
    'a node config',
    '''
/- disabled true
server host="localhost" port=8080 {
  tls #true
  retries #false
  fallback #null
}
''',
  ),
  (
    'starlark',
    'a Bazel module file',
    '''
bazel_dep(name = "rules_cc", version = "0.0.9")
load("@rules_cc//cc:defs.bzl", "cc_library")
cc_library(
    name = "demo",
    srcs = glob(["*.cc"]),
)
''',
  ),
  (
    'metal',
    'a compute shader',
    '''
#include <metal_stdlib>
using namespace metal;
kernel void add(device const float4* a [[buffer(0)]],
                uint id [[thread_position_in_grid]]) {
  float4 v = a[id];
}
''',
  ),
  (
    'jinja',
    'an HTML template',
    '''
{# page header #}
<div class="card">
  {% if user.active %}
    <p>{{ user.name | upper }}</p>
  {% endif %}
</div>
''',
  ),
  (
    'handlebars',
    'an HTML template',
    '''
{{!-- list template --}}
<ul>
  {{#each items}}
    <li>{{@index}}: {{this}}</li>
  {{/each}}
</ul>
''',
  ),
  (
    'latex',
    'a chapter with no preamble',
    r'''
\chapter{Results}
We compare the two methods.
\begin{itemize}
  \item the first
  \item the second
\end{itemize}
''',
  ),
  (
    'nginx',
    'one server with static files',
    r'''
server {
    listen 8080;
    root /srv/www;
    location /assets/ {
        try_files $uri =404;
    }
}
''',
  ),
  (
    'batch',
    'a script in capitals',
    '''
@ECHO OFF
SET NAME=world
IF NOT EXIST build MKDIR build
ECHO Hello %NAME%
''',
  ),
  (
    'swift',
    'a test case',
    '''
import XCTest
@testable import weather

class ForecastTests: XCTestCase {
  func testEmpty() throws {
    let forecast = Forecast()
    XCTAssertNil(forecast.today)
  }
}
''',
  ),
  (
    'swift',
    'a package manifest',
    '''
import PackageDescription
let package = Package(
    name: "weather",
    platforms: [.iOS("13.0")],
    targets: [.target(name: "weather")]
)
''',
  ),
  (
    'objc',
    'Objective-C++ with C++ in it',
    '''
#include <vector>
#import "Canvas.h"

namespace paint {
class Layer : public Surface {
 public:
  explicit Layer(NSView* view) : view_(view) {}
  void draw() { [view_ setNeedsDisplay:YES]; }
 private:
  NSView* view_;
  std::vector<int> dirty_;
};
}
''',
  ),
  (
    'objc',
    'Objective-C++ with no #import',
    '''
#include "sampler.h"

namespace paint {
Sampler::Sampler(id<MTLDevice> device) : device_(device) {}
std::shared_ptr<State> Sampler::get(const Key& key) const {
  auto found = states_.find(key);
  return found == states_.end() ? nullptr : found->second;
}
}
''',
  ),
  (
    'protobuf',
    'a file with options of other languages',
    '''
syntax = "proto3";

package weather.v1;

option java_package = "com.example.weather";
option go_package = "example.com/weather;weather";

message Forecast {
  int64 day = 1;
}
''',
  ),
  (
    'makefile',
    'recipes under rules',
    r'''
NAME = weather
OUT = build

$(OUT)/$(NAME): main.c
	mkdir -p $(OUT)
	cc -o $@ main.c

run: $(OUT)/$(NAME)
	./$(OUT)/$(NAME) --verbose
''',
  ),
  (
    'perl',
    'a module',
    r'''
package Weather::Report;

use strict;
use warnings;

our $VERSION = '1.0';

sub new {
    my ($class, %args) = @_;
    return bless \%args, $class;
}
''',
  ),
  (
    'perl',
    'documentation',
    '''
=head1 NAME

Weather::Report - print the weather

=head1 SYNOPSIS

    weather --city Oslo
''',
  ),
  (
    'javascript',
    'prototypes',
    '''
var Forecast = function(city) {
  this.city = city;
};

Forecast.prototype.load = function(done) {
  var self = this;
  request(self.city, function(error, body) {
    done(error, body);
  });
};

module.exports = Forecast;
''',
  ),
  (
    'javascript',
    'minified',
    '''
!function(e){var t={};function n(r){if(t[r])return t[r].exports;var o=t[r]={exports:{}};return e[r].call(o.exports,o,o.exports,n),o.exports}n.d=function(e,t){Object.defineProperty(e,t,{get:t})},n(0)}([]);
''',
  ),
  (
    'javascript',
    'JSX with no types',
    '''
import React from 'react';

export default function Card({ title, items }) {
  return (
    <div className="card">
      <h2>{title}</h2>
      {items.map((item) => <p key={item}>{item}</p>)}
    </div>
  );
}
''',
  ),
  (
    'dart',
    'relative imports and new class words',
    '''
import '../model/forecast.dart';

sealed class Result {
  const Result();
}

final class Loaded extends Result {
  const Loaded({required this.forecast});

  final Forecast forecast;
}
''',
  ),
  (
    'markdown',
    'prose with words of SQL',
    '''
# Choosing a plan

Select the plan you need from the list, where each one is described.
Update your order by writing to us.

## Price

Join where you like.

## Limits

From the second month on, you pay for what you use.
''',
  ),
  (
    'glsl',
    'a shader with includes',
    '''
#include "lib/color.glsl"

vec3 tint(vec3 color, float amount)
{
    return mix(color, vec3(1.0), amount);
}
''',
  ),
  (
    'assembly',
    'a file for the C preprocessor',
    '''
#include "asm.h"

.globl start_up
start_up:
\tpushq %rbx
\tmovq %rdi, %rbx
\tpopq %rbx
\tret
''',
  ),
  (
    'powershell',
    'a script holding C#',
    r'''
$ErrorActionPreference = 'Stop'
$source = @"
using System;
public static class Clock { public static int Now() { return 1; } }
"@
Add-Type -TypeDefinition $source
''',
  ),
  (
    'c',
    'a license header before the code',
    '''
/*
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are
 * met. Import the list from the class below and select a new type.
 */
#include <stdint.h>

int scale(int value) { return value * 3; }
''',
  ),
  (
    'html',
    'a page that uses double braces',
    '''
<!doctype html>
<html lang="en">
<body>
  <template id="row">
    <li>{{ item.name }}</li>
  </template>
  <div class="list">{{ range .Pages }}</div>
</body>
</html>
''',
  ),
  (
    'handlebars',
    'a fragment of a template engine',
    '''
<div class="post">
  <h2>{{ title }}</h2>
  {{#if author}}
    <p class="by">{{ author.name }}</p>
  {{/if}}
  <a href="{{ url }}">Read</a>
</div>
''',
  ),
  (
    'vue',
    'bound attributes and no script',
    '''
<div class="list">
  <item v-for="entry in entries" :key="entry.id" :value="entry" />
  <button @click="reload">{{ label }}</button>
</div>
''',
  ),
  (
    'typescript',
    'imported types',
    '''
import type { Config } from './config';
import { type Entry, load } from './load';

export function read(config: Config) {
  const modes = ['a', 'b'] as const;
  return load(config, modes);
}
''',
  ),
  (
    'typescript',
    'generics on their own lines',
    '''
import { Node } from './node';
import { walk } from 'react';

export class Trie {
  private root: Node;

  insert(word: string): void {
    walk(this.root, word);
  }

  size(): number {
    return this.root.count;
  }
}
''',
  ),
  (
    'tsx',
    'state with a type',
    '''
export function Picker() {
  const [value, setValue] = useState<string | null>(null);
  return <Select value={value} onChange={setValue} />;
}
''',
  ),
  (
    'yaml',
    'a workflow with a script in it',
    '''
name: Release
on:
  push:
    tags: ['v*']
jobs:
  publish:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/github-script@v7
        with:
          script: |
            const fs = require('fs');
            const text = fs.readFileSync('notes.txt', 'utf8');
            console.log(text);
            module.exports = text;
      - run: |
          set -e
          if [ -f build.sh ]; then
            ./build.sh && echo "done"
          fi
''',
  ),
  (
    'python',
    'a long module docstring',
    '''
"""Read the settings of a project.

The settings are kept in a file = one per project, and the values are:

name = "the name"
let the rest match with the default of type int or bool.
{"a": 1, "b": 2, "c": 3}

[section]
key = value
"""

__all__ = ["load"]

import os


def load(path):
    return os.path.exists(path)
''',
  ),
  (
    'cmake',
    'documentation in a bracket comment',
    r'''
#[=======================================================================[.rst:
FindWeather
-----------

Python example::

  def main():
      print("hi")

.. code-block:: cpp

  #include <iostream>
  std::cout << 1;
#]=======================================================================]

if(NOT WEATHER_FOUND)
  find_path(WEATHER_INCLUDE_DIR weather.h HINTS ${WEATHER_ROOT_DIR})
  set(WEATHER_INCLUDE_DIRS ${WEATHER_INCLUDE_DIR})
endif()
''',
  ),
  (
    'bash',
    'array length without a shebang',
    r'''
arr=(one two three)
echo "count: ${#arr[@]}"
for item in "${arr[@]}"; do
  echo "$item"
done
''',
  ),
  (
    'bash',
    'a script that calls Python',
    r'''
# Collect the versions.
set -e
test -s versions.txt && \
  python3 -c '
import sys
for line in open("versions.txt"):
    print(line.strip())
'
[ -f out.log ] && rm out.log
''',
  ),
  (
    'bash',
    'quoted settings under a comment',
    '''
# weatherConfig.sh --
#
# This file holds the settings of the build.

WEATHER_VERSION='4.3'
WEATHER_LIB_FILE='libweather.so'
WEATHER_LIBS='-lm -ldl'
WEATHER_CC_FLAGS='-pipe -O2'
''',
  ),
  (
    'python',
    'a template of a Dockerfile in a string',
    '''
import textwrap


def render(name):
    text = """
RUN pip install .
WORKDIR /srv
ENTRYPOINT ["python"]
"""
    return textwrap.dedent(text) + name
''',
  ),
  (
    'lua',
    'an example in a long comment',
    '''
--[[
Usage:

```
# Title
## Part
```
]]

local M = {}

function M.setup(opts)
  for key, value in pairs(opts) do
    M[key] = value
  end
end

return M
''',
  ),
  (
    'lua',
    'functions with no local',
    '''
-- Colors of the theme.
-- One table per mode.
function colors(theme)
  return theme.colors
end

function setup(theme)
  apply(colors(theme))
end

function reset()
  setup(default_theme)
end
''',
  ),
];
