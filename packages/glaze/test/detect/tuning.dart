// The samples the scores are tuned on. `corpus.dart` checks them.

/// Samples by the name of their language.
const tuning = <String, String>{
  'c': r'''
#include <string.h>
#define MAX_LEN 128

typedef struct {
    char name[MAX_LEN];
    size_t used;
} buffer_t;

void buffer_init(buffer_t *b) {
    memset(b, 0, sizeof(*b));
    printf("%zu\n", b->used);
}
''',
  'cpp': '''
#pragma once
#include <string>

namespace app {

template <typename T>
class Ring {
public:
    explicit Ring(size_t n) : data_(n) {}
    const T& at(size_t i) const noexcept { return data_[i]; }
private:
    std::vector<T> data_;
};

}  // namespace app
''',
  'java': '''
public class Main {
    interface Shape {
        double area();
    }

    public static void main(String[] args) {
        Map<String, Integer> counts = new HashMap<>();
        for (String arg : args) {
            counts.merge(arg, 1, Integer::sum);
        }
        System.out.println(counts);
    }
}
''',
  'csharp': '''
using System.Text.Json;

namespace Api;

public sealed record Item(string Name, int Count);

public static class Loader
{
    public static List<Item> Load(string json)
    {
        var items = JsonSerializer.Deserialize<List<Item>>(json);
        if (items is null) throw new InvalidOperationException();
        return items.Where(i => i.Count > 0).ToList();
    }
}
''',
  'kotlin': r'''
object Cache {
    private val map = HashMap<String, Int>()

    fun put(key: String, value: Int) {
        map[key] = value
    }

    fun sum(): Int = map.values.sum()
}

fun main() {
    val names = listOf("a", "b")
    names.forEach { Cache.put(it, it.length) }
    println("total ${Cache.sum()}")
}
''',
  'groovy': r'''
pipeline {
    agent any
    stages {
        stage('Build') {
            steps {
                sh './gradlew build'
            }
        }
    }
}

def names = ['a', 'b']
names.each { name ->
    println "hello ${name}"
}
''',
  'javascript': '''
import fs from 'fs';

const cache = new Map();

export default function read(file) {
  if (cache.has(file)) return cache.get(file);
  const data = fs.readFileSync(file, 'utf8');
  cache.set(file, data);
  return data;
}

document.querySelectorAll('a').forEach((link) => {
  link.addEventListener('click', function (event) {
    if (event.target !== null) event.preventDefault();
  });
});
''',
  'typescript': '''
enum Level { Low, High }

class Logger<T extends object> {
  private entries: T[] = [];

  constructor(private readonly level: Level = Level.Low) {}

  log(entry: T): void {
    this.entries.push(entry);
  }

  get size(): number {
    return this.entries.length;
  }
}

export const logger = new Logger<{ msg: string }>();
''',
  'tsx': r'''
import { useEffect } from 'react';

interface ListProps {
  items: string[];
}

const List: React.FC<ListProps> = ({ items }) => {
  useEffect(() => {
    document.title = `${items.length} items`;
  }, [items]);

  return (
    <ul className="list">
      {items.map((item) => <li key={item}>{item}</li>)}
    </ul>
  );
};
''',
  'css': '''
:root {
  --accent: #0af;
}

h1, h2 {
  font-size: 2rem;
  line-height: 1.2;
}

a::after {
  content: "";
  position: absolute;
  width: 100%;
  background: var(--accent);
}
''',
  'scss': r'''
%panel {
  padding: 1rem;
}

@each $name, $color in $themes {
  .btn-#{$name} {
    @extend %panel;
    background: $color;
    & + & {
      margin-left: 4px;
    }
  }
}
''',
  'python': '''
import asyncio

class Worker:
    def __init__(self, name):
        self.name = name

    async def run(self, queue):
        while True:
            item = await queue.get()
            if item is None:
                break
            try:
                print(self.name, item)
            except ValueError as error:
                raise RuntimeError("bad") from error
''',
  'ruby': '''
class User < ApplicationRecord
  has_many :posts, dependent: :destroy
  validates :email, presence: true

  def display_name
    return email if name.nil?
    "#{name} <#{email}>"
  end

  def self.active
    where(active: true).order(:created_at)
  end
end
''',
  'bash': r'''
usage() {
  echo "usage: $0 [-v] file"
  exit 1
}

verbose=0
while getopts "v" opt; do
  case $opt in
    v) verbose=1 ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))

[[ -f "$1" ]] || usage
grep -c . "$1" | sort -n
sudo apt-get install -y curl
''',
  'dockerfile': r'''
FROM python:3.12-slim
LABEL maintainer="ops"
ARG VERSION=1.0
ENV PYTHONUNBUFFERED=1
RUN apt-get update && \
    apt-get install -y --no-install-recommends curl && \
    rm -rf /var/lib/apt/lists/*
WORKDIR /srv
ADD requirements.txt .
RUN pip install -r requirements.txt
USER nobody
ENTRYPOINT ["python", "-m", "server"]
''',
  'makefile': r'''
PREFIX ?= /usr/local
BIN = tool

.PHONY: install test

build: $(BIN)

$(BIN): main.go
	go build -o $@ .

install: build
	install -Dm755 $(BIN) $(DESTDIR)$(PREFIX)/bin/$(BIN)

test:
	@go test ./...
ifeq ($(CI),true)
	@echo done
endif
''',
  'ocaml': r'''
open Printf

module StringMap = Map.Make (String)

let count words =
  List.fold_left
    (fun acc w ->
      let n = try StringMap.find w acc with Not_found -> 0 in
      StringMap.add w (n + 1) acc)
    StringMap.empty words

let () =
  count ["a"; "b"; "a"]
  |> StringMap.iter (fun k v -> printf "%s %d\n" k v);;
''',
  'fsharp': r'''
module Inventory

open System.IO

type Item = { Name: string; Count: int }

let load (path: string) =
    File.ReadAllLines path
    |> Array.map (fun line -> { Name = line; Count = 1 })

let mutable total = 0
for item in load "items.txt" do
    total <- total + item.Count
printfn $"total {total}"
''',
  'haskell': '''
{-# LANGUAGE OverloadedStrings #-}
module Main where

import Control.Monad (forM_)

newtype Name = Name String

class Pretty a where
  pretty :: a -> String

instance Pretty Name where
  pretty (Name n) = n

greet :: Maybe Name -> String
greet Nothing = "nobody"
greet (Just n) = "hello " ++ pretty n
''',
  'go': '''
package store

import "errors"

var ErrMissing = errors.New("missing")

type Store interface {
	Get(key string) (string, error)
}

type memory map[string]string

func (m memory) Get(key string) (string, error) {
	v, ok := m[key]
	if !ok {
		return "", ErrMissing
	}
	return v, nil
}
''',
  'swift': r'''
import SwiftUI

struct ContentView: View {
    @State private var count = 0

    var body: some View {
        VStack(spacing: 8) {
            Text("Count: \(count)")
            Button("Add") { count += 1 }
        }
        .padding()
    }
}

extension Int {
    func doubled() -> Int { self * 2 }
}
''',
  'rust': '''
use std::io::{self, BufRead};

enum Command<'a> {
    Say(&'a str),
    Quit,
}

fn parse(line: &str) -> Command {
    match line.trim() {
        "quit" => Command::Quit,
        other => Command::Say(other),
    }
}

fn main() -> io::Result<()> {
    for line in io::stdin().lock().lines() {
        let line = line?;
        if let Command::Say(text) = parse(&line) {
            println!("{text}");
        }
    }
    Ok(())
}
''',
  'zig': '''
const std = @import("std");
const testing = std.testing;

pub const Error = error{ Empty };

fn sum(values: []const u32) Error!u32 {
    if (values.len == 0) return Error.Empty;
    var total: u32 = 0;
    for (values) |v| total += v;
    return total;
}

test "sum" {
    try testing.expectEqual(@as(u32, 3), try sum(&.{ 1, 2 }));
}
''',
  'json': '''
[
  {
    "id": 1,
    "title": "first",
    "tags": [],
    "meta": null
  },
  {
    "id": 2,
    "title": "second",
    "done": false
  }
]
''',
  'yaml': '''
services:
  db:
    image: postgres:16
    environment:
      POSTGRES_PASSWORD: secret
    ports:
      - "5432:5432"
    volumes:
      - data:/var/lib/postgresql/data

volumes:
  data: {}
''',
  'markdown': '''
## Changelog

### 1.2.0

- Added `--verbose` flag.
- Fixed a crash on _empty_ input.
- See [the docs](docs/usage.md) for details.

| Option | Meaning |
| ------ | ------- |
| `-v`   | verbose |
''',
  'diff': '''
--- config.old	2024-01-01
+++ config.new	2024-01-02
@@ -1,4 +1,4 @@
 [server]
-port = 80
+port = 8080
 host = 0.0.0.0
@@ -9,3 +9,2 @@
 [log]
-level = debug
 file = app.log
''',
  'html': '''
<div class="card">
  <img src="photo.jpg" alt="A photo">
  <div class="body">
    <h3>Title</h3>
    <p>Some text with a <a href="/more">link</a>.</p>
    <ul>
      <li>One</li>
      <li>Two</li>
    </ul>
  </div>
</div>
<style>
  .card { border: 0; }
</style>
''',
  'sql': '''
select u.id, u.email, count(p.id) as posts
from users u
left join posts p on p.user_id = u.id
where u.deleted_at is null
  and u.created_at >= '2024-01-01'
group by u.id, u.email
having count(p.id) > 3
order by posts desc;

update users set active = false where last_seen < now() - interval '1 year';
insert into audit (action) values ('cleanup');
''',
  'php': r'''
<?php
require_once __DIR__ . '/vendor/autoload.php';

function render(array $rows): void {
    foreach ($rows as $key => $row) {
        echo "<li>" . htmlspecialchars($row['name']) . "</li>";
    }
}

$db = new PDO('sqlite:app.db');
$rows = $db->query('SELECT name FROM users')->fetchAll();
render($rows);
''',
  'dart': r'''
import 'dart:async';

final class Debouncer {
  Debouncer(this.delay);

  final Duration delay;
  Timer? _timer;

  void call(void Function() action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }
}

Future<void> main() async {
  print('ready ${DateTime.now()}');
}
''',
  'lua': '''
local api = vim.api

local function setup(opts)
  opts = opts or {}
  local group = api.nvim_create_augroup("demo", { clear = true })
  api.nvim_create_autocmd("BufWritePre", {
    group = group,
    callback = function()
      if not opts.enabled then return end
      print("saving " .. #vim.fn.expand("%"))
    end,
  })
end

return { setup = setup }
''',
  'toml': '''
title = "Site"
baseURL = "https://example.org/"

[params]
author = "Someone"
dark = true
menu = ["home", "about"]

[[posts]]
name = "first"
date = 2024-03-01T10:00:00Z
''',
  'ini': '''
; user settings
[core]
editor=vim
autocrlf = false

[alias]
st = status
co = checkout

[remote "origin"]
url = git@example.org:repo.git
''',
  'dotenv': '''
# local settings
DATABASE_URL=postgres://localhost:5432/app
REDIS_URL=redis://localhost
SECRET_KEY="change-me"
DEBUG=true
PORT=3000
LOG_LEVEL=info
''',
  'powershell': r'''
param(
    [string]$Path = ".",
    [switch]$Recurse
)

$files = Get-ChildItem -Path $Path -File -Recurse:$Recurse
foreach ($file in $files) {
    if ($file.Length -gt 1MB) {
        Write-Host "$($file.Name) is large"
    }
}
''',
  'perl': r'''
use strict;
use warnings;

my %seen;
while (my $line = <STDIN>) {
    chomp $line;
    next if $line =~ /^\s*$/;
    $seen{$line}++;
}

foreach my $key (sort keys %seen) {
    print "$key: $seen{$key}\n";
}
''',
  'r': r'''
library(ggplot2)

data <- read.csv("sales.csv", stringsAsFactors = FALSE)
data$total <- data$price * data$count

summarise <- function(df) {
  aggregate(total ~ region, data = df, FUN = sum)
}

result <- summarise(data)
ggplot(result, aes(x = region, y = total)) + geom_col()
''',
  'elixir': '''
defmodule Stack do
  use GenServer

  @impl true
  def init(items), do: {:ok, items}

  @impl true
  def handle_call(:pop, _from, [head | tail]) do
    {:reply, head, tail}
  end

  def total(list), do: list |> Enum.map(&(&1 * 2)) |> Enum.sum()
end
''',
  'scala': r'''
package demo

import scala.concurrent.Future

case class Point(x: Int, y: Int)

object Geometry extends App {
  val points = List(Point(1, 2), Point(3, 4))

  def norm(p: Point): Double = math.sqrt(p.x * p.x + p.y * p.y)

  points.map(norm).foreach(println)
  points match {
    case head :: _ => println(s"first $head")
    case Nil => ()
  }
}
''',
  'objc': '''
#import <Foundation/Foundation.h>

@interface Greeter : NSObject
@property (nonatomic, copy) NSString *name;
- (void)greet;
@end

@implementation Greeter
- (void)greet {
    NSLog(@"Hello %@", self.name);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"hi" object:nil];
}
@end
''',
  'cmake': '''
cmake_minimum_required(VERSION 3.20)
project(demo CXX)

set(CMAKE_CXX_STANDARD 20)
find_package(Threads REQUIRED)

add_library(core src/core.cpp)
target_include_directories(core PUBLIC include)
add_executable(demo main.cpp)
target_link_libraries(demo PRIVATE core Threads::Threads)
''',
  'graphql': r'''
type User {
  id: ID!
  name: String!
  posts(first: Int = 10): [Post!]!
}

type Query {
  user(id: ID!): User
}

query GetUser($id: ID!) {
  user(id: $id) {
    name
  }
}
''',
  'protobuf': '''
syntax = "proto3";

package shop.v1;

message Order {
  string id = 1;
  repeated Item items = 2;
  int64 created_at = 3;
}

service Orders {
  rpc Get(GetRequest) returns (Order);
}
''',
  'hcl': r'''
terraform {
  required_version = ">= 1.5"
}

variable "region" {
  type    = string
  default = "eu-west-1"
}

resource "aws_s3_bucket" "logs" {
  bucket = "logs-${var.region}"
}
''',
  'nix': '''
{ pkgs ? import <nixpkgs> { } }:

pkgs.mkShell {
  buildInputs = with pkgs; [
    dart
    git
  ];

  shellHook = ''
    echo ready
  '';
}
''',
  'http': '''
POST /api/login HTTP/1.1
Host: example.org
Content-Type: application/json
Accept: application/json
Authorization: Bearer token

{"user": "a", "password": "b"}
''',
  'log': '''
2024-05-01 10:00:01.120 INFO  [main] Server started on port 8080
2024-05-01 10:00:02.481 DEBUG [pool-1] Connection opened
2024-05-01 10:00:05.002 WARN  [pool-1] Slow query: 1200ms
2024-05-01 10:00:07.340 ERROR [pool-2] Request failed
java.io.IOException: broken pipe
    at com.example.Server.handle(Server.java:42)
''',
};
