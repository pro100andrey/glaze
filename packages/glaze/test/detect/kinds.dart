// Short samples of the kinds of text that were once named wrong.

/// Name of the language and a sample of it.
const kinds = <(String, String, String)>[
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
];
