/// <reference types="vitest/config" />
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';
import path from 'node:path';

// 开发：/api 与 /mcp 代理到 Erlang 后端；构建：产物直接落到后端静态目录
export default defineConfig({
  plugins: [
  react(), tailwindcss()],
  resolve: {
    alias: { '@': path.resolve(import.meta.dirname, 'src') },
  },
  server: {
    port: 5173,
    proxy: {
      '/api': 'http://127.0.0.1:5000',
      '/mcp': 'http://127.0.0.1:5000',
    },
  },
  build: {
    outDir: path.resolve(import.meta.dirname, '../apps/bosun_web/priv/static'),
    emptyOutDir: true,
    // 最大的块是 mermaid 自带的 elk 布局（elkjs 单个编译产物，约 1.5 MB），打包器拆不了，且只在画 elk 布局的图时懒加载；
    // 改走 Web Worker 不可行（mermaid 交给 elk 的图对象含函数，postMessage 无法克隆）。上限按它留一点余量。
    chunkSizeWarningLimit: 1600,
  },
  test: {
    environment: 'jsdom',
    globals: true,
    setupFiles: ['./src/test/setup.ts'],
    css: false,
  },
});
