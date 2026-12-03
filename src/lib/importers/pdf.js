let pdfjsPromise = null;

async function loadPdfjs() {
  if (!pdfjsPromise) {
    pdfjsPromise = import('pdfjs-dist').then((pdfjs) => {
      pdfjs.GlobalWorkerOptions.workerSrc = new URL(
        'pdfjs-dist/build/pdf.worker.mjs',
        import.meta.url,
      ).toString();
      return pdfjs;
    });
  }
  return pdfjsPromise;
}

function contentToLines(content) {
  const items = (content.items || []).filter((item) => typeof item.str === 'string');
  const lines = [];
  let currentLine = [];
  let currentY = null;

  for (const item of items) {
    const y = item.transform?.[5] ?? 0;
    if (currentY === null || Math.abs(y - currentY) < 2) {
      currentLine.push(item.str);
    } else {
      lines.push(currentLine.join(' ').trim());
      currentLine = [item.str];
    }
    currentY = y;
  }

  if (currentLine.length) lines.push(currentLine.join(' ').trim());
  return lines.filter(Boolean).join('\n');
}

export async function pdfToText(file, { onProgress } = {}) {
  const pdfjs = await loadPdfjs();
  const data = new Uint8Array(await file.arrayBuffer());
  const loadingTask = pdfjs.getDocument({ data });
  const pdf = await loadingTask.promise;
  const pages = [];

  try {
    for (let pageNumber = 1; pageNumber <= pdf.numPages; pageNumber += 1) {
      const page = await pdf.getPage(pageNumber);
      const content = await page.getTextContent();
      pages.push(contentToLines(content));
      onProgress?.(pageNumber, pdf.numPages);
    }
  } finally {
    await pdf.destroy();
  }

  return pages.join('\n\n');
}
