// The checking corpus: code as people paste it, with no shebang and no file
// name. The scores are not tuned on it; `tuning.dart` holds those samples.

/// Samples by the name of their language.
const corpus = <String, String>{
  'c': '''
#include <stdio.h>
#include <stdlib.h>

struct node {
    int value;
    struct node *next;
};

static struct node *push(struct node *head, int value)
{
    struct node *n = malloc(sizeof(struct node));
    if (n == NULL)
        return head;
    n->value = value;
    n->next = head;
    return n;
}
''',
  'cpp': '''
#include <iostream>
#include <vector>
#include <memory>

class Stack {
public:
    void push(int value) { items_.push_back(value); }
    bool empty() const { return items_.empty(); }
private:
    std::vector<int> items_;
};

int main() {
    auto stack = std::make_unique<Stack>();
    stack->push(3);
    std::cout << stack->empty() << std::endl;
}
''',
  'java': '''
package com.example.shop;

import java.util.ArrayList;
import java.util.List;

public class Cart {
    private final List<Item> items = new ArrayList<>();

    public void add(Item item) {
        if (item == null) {
            throw new IllegalArgumentException("item");
        }
        items.add(item);
    }

    @Override
    public String toString() {
        return "Cart(" + items.size() + ")";
    }
}
''',
  'csharp': r'''
using System;
using System.Collections.Generic;
using System.Linq;

namespace Shop.Orders
{
    public class OrderService
    {
        private readonly List<Order> _orders = new();

        public decimal Total { get; private set; }

        public async Task AddAsync(Order order)
        {
            _orders.Add(order);
            Total = _orders.Sum(o => o.Price);
            Console.WriteLine($"added {order.Id}");
        }
    }
}
''',
  'kotlin': r'''
package com.example.users

import kotlinx.coroutines.delay

data class User(val id: Int, val name: String, val email: String?)

class UserRepository {
    private val users = mutableListOf<User>()

    suspend fun load(id: Int): User? {
        delay(100)
        return users.firstOrNull { it.id == id }
    }

    fun greet(user: User) = when (user.email) {
        null -> "Hello, ${user.name}"
        else -> "Mail sent"
    }
}
''',
  'groovy': '''
plugins {
    id 'java'
    id 'application'
}

repositories {
    mavenCentral()
}

dependencies {
    implementation 'com.google.guava:guava:32.1.2-jre'
    testImplementation 'junit:junit:4.13.2'
}

def gitHash = { ->
    def out = new ByteArrayOutputStream()
    out.toString().trim()
}

tasks.named('test') {
    useJUnit()
}
''',
  'javascript': r'''
const express = require('express');
const app = express();

let visits = 0;

app.get('/hello', (req, res) => {
  visits++;
  const name = req.query.name || 'world';
  res.send(`Hello, ${name}! (${visits})`);
});

function shutdown() {
  console.log('bye');
  process.exit(0);
}

process.on('SIGINT', shutdown);
app.listen(3000);
''',
  'typescript': '''
import { readFile } from 'node:fs/promises';

export interface Config {
  port: number;
  host?: string;
  readonly tags: string[];
}

type Result<T> = { ok: true; value: T } | { ok: false; error: string };

export async function load(path: string): Promise<Result<Config>> {
  try {
    const text = await readFile(path, 'utf8');
    return { ok: true, value: JSON.parse(text) as Config };
  } catch (error: unknown) {
    return { ok: false, error: String(error) };
  }
}
''',
  'tsx': '''
import React, { useState } from 'react';

type Props = {
  title: string;
  onSave: (value: string) => void;
};

export function Editor({ title, onSave }: Props) {
  const [value, setValue] = useState<string>('');
  return (
    <div className="editor">
      <h2>{title}</h2>
      <input value={value} onChange={(e) => setValue(e.target.value)} />
      <button onClick={() => onSave(value)}>Save</button>
    </div>
  );
}
''',
  'css': '''
body {
  margin: 0;
  font-family: system-ui, sans-serif;
  color: #222;
}

.card {
  display: flex;
  padding: 16px;
  border: 1px solid #ddd;
  border-radius: 8px;
}

.card:hover {
  box-shadow: 0 2px 8px rgba(0, 0, 0, 0.1);
}

@media (max-width: 600px) {
  .card { flex-direction: column; }
}
''',
  'scss': r'''
@use 'sass:math';

$primary: #3366ff;
$gap: 8px;

@mixin rounded($radius: 4px) {
  border-radius: $radius;
}

.nav {
  display: flex;
  gap: $gap * 2;

  &__item {
    @include rounded(6px);
    color: $primary;

    &:hover {
      color: darken($primary, 10%);
    }
  }
}
''',
  'python': '''
import os
from dataclasses import dataclass


@dataclass
class Entry:
    path: str
    size: int


def walk(root):
    for folder, _, files in os.walk(root):
        for name in files:
            full = os.path.join(folder, name)
            yield Entry(full, os.path.getsize(full))


if __name__ == "__main__":
    total = sum(e.size for e in walk("."))
    print(f"total: {total}")
''',
  'ruby': '''
require 'json'

module Shop
  class Cart
    attr_reader :items

    def initialize
      @items = []
    end

    def add(item)
      @items << item
      self
    end

    def total
      items.map { |i| i[:price] }.sum
    end
  end
end

puts Shop::Cart.new.add({ price: 5 }).total
''',
  'bash': r'''
set -euo pipefail

BACKUP_DIR="${HOME}/backups"
STAMP=$(date +%Y%m%d)

mkdir -p "$BACKUP_DIR"

for project in "$HOME"/projects/*; do
  if [ -d "$project" ]; then
    name=$(basename "$project")
    tar -czf "$BACKUP_DIR/$name-$STAMP.tar.gz" -C "$project" .
    echo "saved $name"
  fi
done

find "$BACKUP_DIR" -mtime +30 -delete
''',
  'dockerfile': '''
FROM node:20-alpine AS build

WORKDIR /app
COPY package*.json ./
RUN npm ci

COPY . .
RUN npm run build

FROM nginx:1.27-alpine
COPY --from=build /app/dist /usr/share/nginx/html
ENV NODE_ENV=production
EXPOSE 80
CMD ["nginx", "-g", "daemon off;"]
''',
  'makefile': r'''
CC := gcc
CFLAGS := -Wall -O2
SRC := $(wildcard src/*.c)
OBJ := $(SRC:.c=.o)

.PHONY: all clean

all: app

app: $(OBJ)
	$(CC) $(CFLAGS) -o $@ $^

%.o: %.c
	$(CC) $(CFLAGS) -c $< -o $@

clean:
	rm -f $(OBJ) app
''',
  'ocaml': r'''
type shape =
  | Circle of float
  | Rect of float * float

let area = function
  | Circle r -> 3.14159 *. r *. r
  | Rect (w, h) -> w *. h

let rec total shapes =
  match shapes with
  | [] -> 0.0
  | s :: rest -> area s +. total rest

let () =
  let shapes = [ Circle 1.0; Rect (2.0, 3.0) ] in
  Printf.printf "%.2f\n" (total shapes)
''',
  'fsharp': '''
open System

type Shape =
    | Circle of radius: float
    | Rect of width: float * height: float

let area shape =
    match shape with
    | Circle r -> Math.PI * r * r
    | Rect (w, h) -> w * h

[<EntryPoint>]
let main argv =
    let shapes = [ Circle 1.0; Rect (2.0, 3.0) ]
    let total = shapes |> List.sumBy area
    printfn "total %.2f" total
    0
''',
  'haskell': r'''
module Shapes (Shape (..), total) where

import Data.List (foldl')
import qualified Data.Map as Map

data Shape
  = Circle Double
  | Rect Double Double
  deriving (Show, Eq)

area :: Shape -> Double
area (Circle r) = pi * r * r
area (Rect w h) = w * h

total :: [Shape] -> Double
total = foldl' (\acc s -> acc + area s) 0

main :: IO ()
main = do
  let shapes = [Circle 1.0, Rect 2.0 3.0]
  print (total shapes)
''',
  'go': r'''
package main

import (
	"fmt"
	"net/http"
	"sync"
)

type Counter struct {
	mu    sync.Mutex
	count int
}

func (c *Counter) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.count++
	fmt.Fprintf(w, "count: %d\n", c.count)
}

func main() {
	err := http.ListenAndServe(":8080", &Counter{})
	if err != nil {
		panic(err)
	}
}
''',
  'swift': r'''
import Foundation

struct Task: Identifiable, Codable {
    let id: UUID
    var title: String
    var done: Bool = false
}

final class TaskStore {
    private(set) var tasks: [Task] = []

    func add(_ title: String) {
        tasks.append(Task(id: UUID(), title: title))
    }

    func pending() -> [Task] {
        return tasks.filter { !$0.done }
    }

    func first(named name: String) -> Task? {
        guard let task = tasks.first(where: { $0.title == name }) else { return nil }
        return task
    }
}
''',
  'rust': '''
use std::collections::HashMap;

#[derive(Debug, Clone)]
pub struct Inventory {
    items: HashMap<String, u32>,
}

impl Inventory {
    pub fn new() -> Self {
        Self { items: HashMap::new() }
    }

    pub fn add(&mut self, name: &str, count: u32) {
        *self.items.entry(name.to_string()).or_insert(0) += count;
    }

    pub fn count(&self, name: &str) -> Option<u32> {
        self.items.get(name).copied()
    }
}
''',
  'zig': r'''
const std = @import("std");

const Point = struct {
    x: f32,
    y: f32,

    pub fn length(self: Point) f32 {
        return @sqrt(self.x * self.x + self.y * self.y);
    }
};

pub fn main() !void {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();

    const p = Point{ .x = 3, .y = 4 };
    std.debug.print("len = {d}\n", .{p.length()});
}
''',
  'json': '''
{
  "name": "weather-widget",
  "version": "1.4.0",
  "private": true,
  "scripts": {
    "start": "vite",
    "build": "vite build"
  },
  "dependencies": {
    "react": "^18.2.0"
  },
  "keywords": ["weather", "widget"],
  "count": 3
}
''',
  'yaml': '''
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Install
        run: npm ci
      - name: Test
        run: npm test
''',
  'markdown': '''
# Weather widget

A small widget that shows the **current weather**.

## Installation

1. Clone the repository.
2. Run the install command:

```sh
npm install
```

## Usage

- Open the [settings page](https://example.com/settings).
- Pick your city.

> The data is updated every hour.
''',
  'diff': '''
diff --git a/src/app.py b/src/app.py
index 3f1a2b4..9c8d7e6 100644
--- a/src/app.py
+++ b/src/app.py
@@ -10,7 +10,8 @@ def main():
     config = load()
-    server = Server(config.port)
+    server = Server(config.host, config.port)
+    server.timeout = 30
     server.start()
 
 
 if __name__ == "__main__":
''',
  'html': '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <title>Sign in</title>
  <link rel="stylesheet" href="style.css">
</head>
<body>
  <form action="/login" method="post">
    <label for="email">Email</label>
    <input id="email" type="email" name="email">
    <button type="submit">Sign in</button>
  </form>
  <script src="app.js"></script>
</body>
</html>
''',
  'sql': '''
CREATE TABLE orders (
    id          SERIAL PRIMARY KEY,
    customer_id INTEGER NOT NULL REFERENCES customers (id),
    total       NUMERIC(10, 2) NOT NULL,
    created_at  TIMESTAMP DEFAULT now()
);

SELECT c.name, SUM(o.total) AS spent
FROM customers c
JOIN orders o ON o.customer_id = c.id
WHERE o.created_at > '2024-01-01'
GROUP BY c.name
ORDER BY spent DESC
LIMIT 10;
''',
  'php': r'''
<?php

namespace App\Controllers;

use App\Models\User;

class UserController
{
    public function show(int $id): string
    {
        $user = User::find($id);
        if ($user === null) {
            return 'not found';
        }

        return sprintf('%s <%s>', $user->name, $user->email);
    }
}
''',
  'dart': r'''
import 'package:flutter/material.dart';

class CounterPage extends StatefulWidget {
  const CounterPage({super.key});

  @override
  State<CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends State<CounterPage> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(child: Text('$_count')),
    );
  }
}
''',
  'lua': '''
local M = {}

local function clamp(value, low, high)
  if value < low then
    return low
  elseif value > high then
    return high
  end
  return value
end

function M.update(player, dt)
  player.x = clamp(player.x + player.vx * dt, 0, 800)
  for i, item in ipairs(player.items) do
    print(i .. ": " .. tostring(item))
  end
end

return M
''',
  'toml': '''
[package]
name = "weather"
version = "0.3.1"
edition = "2021"

[dependencies]
serde = { version = "1.0", features = ["derive"] }
tokio = { version = "1", features = ["full"] }

[profile.release]
lto = true
codegen-units = 1
''',
  'solidity': '''
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

contract Vault {
    mapping(address => uint256) private balances;

    event Deposit(address indexed from, uint256 amount);

    function deposit() external payable {
        require(msg.value > 0, "empty");
        balances[msg.sender] += msg.value;
        emit Deposit(msg.sender, msg.value);
    }
}
''',
  'julia': r'''
module Shapes

using LinearAlgebra

struct Circle
    radius::Float64
end

area(c::Circle) = pi * c.radius^2

function total(shapes::Vector{Circle})
    result = 0.0
    for s in shapes
        result += area(s)
    end
    println("total: $result")
    return result
end

end
''',
  'clojure': '''
(ns weather.core
  (:require [clojure.string :as str]))

(def cities ["Oslo" "Lima"])

(defn greet
  "Says hello to a city."
  [city]
  (str "Hello, " (str/upper-case city)))

(defn -main [& args]
  (doseq [city cities]
    (println (greet city))))
''',
  'erlang': '''
-module(counter).
-export([start/0, loop/1]).

start() ->
    spawn(?MODULE, loop, [0]).

loop(Count) ->
    receive
        {add, From} ->
            From ! {ok, Count + 1},
            loop(Count + 1);
        stop ->
            io:format("done: ~p~n", [Count])
    end.
''',
  'latex': r'''
\documentclass[11pt]{article}
\usepackage{amsmath}
\title{Shapes}

\begin{document}
\maketitle

\section{Areas}
The area of a circle is $\pi r^2$, see~\cite{euclid}.

\begin{equation}
  A = \int_0^r 2 \pi x \, dx
\end{equation}

\end{document}
''',
  'nginx': r'''
upstream backend {
    server 127.0.0.1:8080;
}

server {
    listen 80;
    server_name example.com;

    location / {
        proxy_pass http://backend;
        proxy_set_header Host $host;
    }

    location ~* \.(png|css)$ {
        expires 30d;
    }
}
''',
  'batch': '''
@echo off
setlocal
rem Copy the build output.
set "OUT=%~dp0out"

if not exist "%OUT%" mkdir "%OUT%"
for %%f in (*.dll) do (
    copy /y "%%f" "%OUT%" >nul
)
if errorlevel 1 goto :failed
exit /b 0

:failed
echo Copy failed
exit /b 1
''',
};
