export function download(blob, filename) {
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename;
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 2000);
}

export function pickFile() {
  return new Promise((resolve, reject) => {
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = '.json,application/json';
    input.style.display = 'none';
    const cleanup = () => input.remove();
    input.oncancel = () => {
      cleanup();
      resolve(null);
    };
    input.onchange = () => {
      const file = input.files?.[0];
      cleanup();
      if (file) {
        file.text().then(
          (text) => resolve(text.startsWith('\uFEFF') ? text.slice(1) : text),
          reject,
        );
      } else {
        resolve(null);
      }
    };
    document.body.append(input);
    input.click();
  });
}
