const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('upm', {
  call: (cmd, body) => ipcRenderer.invoke('upm', cmd, body),
  // Ruby の処理の進捗（Executing ウィンドウ用）
  onProgress: fn => ipcRenderer.on('upm-progress', (_e, ev) => fn(ev)),
  // main.js 内の想定外のエラー（アプリ内の ERROR ウィンドウに出す）
  onError: fn => ipcRenderer.on('upm-error', (_e, ev) => fn(ev)),
});
