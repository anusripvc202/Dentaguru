// Auto-ported from backend/src/utils/exportFormatters.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from 'node:zlib';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "zlib": return __dep_0;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/exportFormatters`);
  }
}

const zlib = require('zlib');

// ============================================================================
// GS HEALTH — PURE NODE.JS DATA EXPORT FORMATTERS (.csv, .xlsx, .pdf)
// Zero third-party dependencies. Safe against formula/XML/PDF injection.
// ============================================================================

const XML_UNSAFE_CTRL = /[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/g;

function cleanCellValue(val) {
    if (val === null || val === undefined) return '';
    if (Array.isArray(val)) {
        return val
            .map((v) => cleanCellValue(v))
            .filter(Boolean)
            .join(', ');
    }
    if (typeof val === 'object') {
        if (val instanceof Date && !Number.isNaN(val.getTime())) {
            return val.toISOString();
        }
        try {
            return JSON.stringify(val);
        } catch (_) {
            return String(val);
        }
    }
    return String(val).replace(XML_UNSAFE_CTRL, '').trim();
}

function neutralizeSpreadsheetFormula(str) {
    if (!str) return '';
    const first = str[0];
    if (first === '=' || first === '@' || first === '\t' || first === '\r') {
        return `'${str}`;
    }
    // Preserve normal phone numbers like "+91 9876543210" or negative numbers like "-5",
    // but neutralize formula-like expressions such as "+cmd|...", "+SUM(A1)", "-2+3".
    if ((first === '+' || first === '-') && !/^[+-]\d[\d\s\-()]*$/.test(str)) {
        return `'${str}`;
    }
    return str;
}

function escapeXml(str) {
    return String(str || '')
        .replace(XML_UNSAFE_CTRL, '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&apos;');
}

// ----------------------------------------------------------------------------
// 1. RFC-4180 CSV GENERATOR (UTF-8 BOM for clean Excel Unicode handling)
// ----------------------------------------------------------------------------
function escapeCsvField(raw) {
    const safe = neutralizeSpreadsheetFormula(cleanCellValue(raw));
    if (/[",\r\n]/.test(safe)) {
        return `"${safe.replace(/"/g, '""')}"`;
    }
    return safe;
}

function buildCsvBuffer({ columns = [], rows = [] }) {
    const headerLine = columns.map((c) => escapeCsvField(c.label || c.key)).join(',');
    const dataLines = rows.map((row) =>
        columns.map((c) => escapeCsvField(row ? row[c.key] : '')).join(',')
    );
    const content = `\uFEFF${[headerLine, ...dataLines].join('\r\n')}\r\n`;
    return Buffer.from(content, 'utf8');
}

// ----------------------------------------------------------------------------
// 2. STANDARDS-COMPLIANT OOXML EXCEL (.xlsx) GENERATOR (Built-in zlib + CRC32)
// ----------------------------------------------------------------------------
const CRC32_TABLE = (() => {
    const table = new Uint32Array(256);
    for (let i = 0; i < 256; i++) {
        let c = i;
        for (let k = 0; k < 8; k++) {
            c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
        }
        table[i] = c >>> 0;
    }
    return table;
})();

function crc32(buf) {
    let crc = 0xFFFFFFFF;
    for (let i = 0; i < buf.length; i++) {
        crc = CRC32_TABLE[(crc ^ buf[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) >>> 0;
}

function createZipBuffer(entries) {
    const localParts = [];
    const centralParts = [];
    let offset = 0;

    for (const entry of entries) {
        const nameBuf = Buffer.from(entry.name, 'utf8');
        const rawBuf = Buffer.isBuffer(entry.content)
            ? entry.content
            : Buffer.from(String(entry.content), 'utf8');
        const compressed = zlib.deflateRawSync(rawBuf, { level: 6 });
        const crc = crc32(rawBuf);

        // Local file header (30 bytes + filename)
        const localHeader = Buffer.alloc(30);
        localHeader.writeUInt32LE(0x04034B50, 0); // signature
        localHeader.writeUInt16LE(20, 4);         // version needed (2.0)
        localHeader.writeUInt16LE(0x0800, 6);     // UTF-8 filename flag
        localHeader.writeUInt16LE(8, 8);          // deflate compression
        localHeader.writeUInt16LE(0, 10);         // mod time
        localHeader.writeUInt16LE(0x21, 12);      // mod date
        localHeader.writeUInt32LE(crc, 14);
        localHeader.writeUInt32LE(compressed.length, 18);
        localHeader.writeUInt32LE(rawBuf.length, 22);
        localHeader.writeUInt16LE(nameBuf.length, 26);
        localHeader.writeUInt16LE(0, 28);         // extra len

        localParts.push(localHeader, nameBuf, compressed);

        // Central directory header (46 bytes + filename)
        const centralHeader = Buffer.alloc(46);
        centralHeader.writeUInt32LE(0x02014B50, 0);
        centralHeader.writeUInt16LE(20, 4);       // version made by
        centralHeader.writeUInt16LE(20, 6);       // version needed
        centralHeader.writeUInt16LE(0x0800, 8);   // UTF-8 flag
        centralHeader.writeUInt16LE(8, 10);       // deflate
        centralHeader.writeUInt16LE(0, 12);
        centralHeader.writeUInt16LE(0x21, 14);
        centralHeader.writeUInt32LE(crc, 16);
        centralHeader.writeUInt32LE(compressed.length, 20);
        centralHeader.writeUInt32LE(rawBuf.length, 24);
        centralHeader.writeUInt16LE(nameBuf.length, 28);
        centralHeader.writeUInt16LE(0, 30);       // extra len
        centralHeader.writeUInt16LE(0, 32);       // comment len
        centralHeader.writeUInt16LE(0, 34);       // disk number
        centralHeader.writeUInt16LE(0, 36);       // internal attrs
        centralHeader.writeUInt32LE(0, 38);       // external attrs
        centralHeader.writeUInt32LE(offset, 42);  // relative offset

        centralParts.push(centralHeader, nameBuf);
        offset += localHeader.length + nameBuf.length + compressed.length;
    }

    const centralDirBuf = Buffer.concat(centralParts);
    const eocd = Buffer.alloc(22);
    eocd.writeUInt32LE(0x06054B50, 0);
    eocd.writeUInt16LE(0, 4);
    eocd.writeUInt16LE(0, 6);
    eocd.writeUInt16LE(entries.length, 8);
    eocd.writeUInt16LE(entries.length, 10);
    eocd.writeUInt32LE(centralDirBuf.length, 12);
    eocd.writeUInt32LE(offset, 16);
    eocd.writeUInt16LE(0, 20);

    return Buffer.concat([...localParts, centralDirBuf, eocd]);
}

function columnIndexToLetter(index) {
    let n = index + 1;
    let letters = '';
    while (n > 0) {
        const rem = (n - 1) % 26;
        letters = String.fromCharCode(65 + rem) + letters;
        n = Math.floor((n - 1) / 26);
    }
    return letters;
}

function sanitizeSheetName(raw, fallback = 'Data') {
    const cleaned = String(raw || fallback)
        .replace(/[\\/?*[\]:]/g, ' ')
        .replace(/\s+/g, ' ')
        .trim()
        .slice(0, 31);
    return cleaned || fallback;
}

function buildWorksheetXml({ columns = [], rows = [], freezeHeader = true }) {
    const colWidths = columns.map((c) => {
        let maxLen = Math.max(10, String(c.label || c.key || '').length + 3);
        const sampleCount = Math.min(rows.length, 200);
        for (let i = 0; i < sampleCount; i++) {
            const val = cleanCellValue(rows[i]?.[c.key]);
            if (val.length + 2 > maxLen) {
                maxLen = Math.min(48, val.length + 2);
            }
        }
        return maxLen;
    });

    const colsXml = colWidths
        .map((w, idx) => `<col min="${idx + 1}" max="${idx + 1}" width="${w}" customWidth="1"/>`)
        .join('');

    const rowXmlParts = [];

    // Row 1: Header row (style s="1": navy background, white bold text)
    const headerCells = columns.map((col, cIdx) => {
        const ref = `${columnIndexToLetter(cIdx)}1`;
        const label = escapeXml(cleanCellValue(col.label || col.key));
        return `<c r="${ref}" t="inlineStr" s="1"><is><t xml:space="preserve">${label}</t></is></c>`;
    });
    rowXmlParts.push(`<row r="1" ht="24" customHeight="1">${headerCells.join('')}</row>`);

    // Data rows (alternating styles s="2" white, s="3" soft slate tint)
    for (let rIdx = 0; rIdx < rows.length; rIdx++) {
        const excelRowNum = rIdx + 2;
        const styleId = rIdx % 2 === 1 ? 3 : 2;
        const row = rows[rIdx] || {};
        const cells = columns.map((col, cIdx) => {
            const ref = `${columnIndexToLetter(cIdx)}${excelRowNum}`;
            const rawVal = row[col.key];
            if (typeof rawVal === 'number' && Number.isFinite(rawVal)) {
                return `<c r="${ref}" s="${styleId}"><v>${rawVal}</v></c>`;
            }
            const safeVal = escapeXml(neutralizeSpreadsheetFormula(cleanCellValue(rawVal)));
            return `<c r="${ref}" t="inlineStr" s="${styleId}"><is><t xml:space="preserve">${safeVal}</t></is></c>`;
        });
        rowXmlParts.push(`<row r="${excelRowNum}">${cells.join('')}</row>`);
    }

    const sheetViews = freezeHeader
        ? '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
        : '<sheetViews><sheetView workbookViewId="0"/></sheetViews>';

    return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  ${sheetViews}
  <sheetFormatPr defaultRowHeight="19"/>
  <cols>${colsXml}</cols>
  <sheetData>${rowXmlParts.join('')}</sheetData>
</worksheet>`;
}

function buildXlsxBuffer({ sheetName = 'Export', columns = [], rows = [], metadata = {} }) {
    const safeMainSheet = sanitizeSheetName(sheetName, 'Data');
    const summaryColumns = [
        { key: 'field', label: 'Export Property' },
        { key: 'value', label: 'Value' },
    ];
    const summaryRows = [
        { field: 'Application', value: 'GS Health — Admin Data Export' },
        { field: 'Report Title', value: metadata.title || safeMainSheet },
        { field: 'Category', value: metadata.categoryLabel || metadata.category || safeMainSheet },
        { field: 'Total Exported Records', value: rows.length },
        { field: 'Date Range', value: metadata.dateRange || 'All Available Dates' },
        { field: 'Status Filter', value: metadata.statusFilter || 'All' },
        { field: 'Doctor Filter', value: metadata.doctorFilter || 'All' },
        { field: 'Clinic Filter', value: metadata.clinicFilter || 'All' },
        { field: 'Exported By', value: metadata.exportedBy || 'Main Admin' },
        { field: 'Generated At (IST)', value: metadata.generatedAt || new Date().toISOString() },
    ];

    const sheet1Xml = buildWorksheetXml({ columns, rows, freezeHeader: true });
    const sheet2Xml = buildWorksheetXml({ columns: summaryColumns, rows: summaryRows, freezeHeader: true });

    const stylesXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <fonts count="2">
    <font><sz val="10"/><color rgb="FF0F172A"/><name val="Calibri"/></font>
    <font><b/><sz val="10"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
  </fonts>
  <fills count="4">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF0B2B5C"/><bgColor indexed="64"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFF8FAFC"/><bgColor indexed="64"/></patternFill></fill>
  </fills>
  <borders count="2">
    <border><left/><right/><top/><bottom/><diagonal/></border>
    <border>
      <left style="thin"><color rgb="FFE2E8F0"/></left>
      <right style="thin"><color rgb="FFE2E8F0"/></right>
      <top style="thin"><color rgb="FFE2E8F0"/></top>
      <bottom style="thin"><color rgb="FFE2E8F0"/></bottom>
      <diagonal/>
    </border>
  </borders>
  <cellStyleXfs count="1">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
  </cellStyleXfs>
  <cellXfs count="4">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment vertical="center"/></xf>
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyFont="1" applyBorder="1" applyAlignment="1"><alignment vertical="center"/></xf>
    <xf numFmtId="0" fontId="0" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1" applyAlignment="1"><alignment vertical="center"/></xf>
  </cellXfs>
</styleSheet>`;

    const workbookXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
    <sheet name="${escapeXml(safeMainSheet)}" sheetId="1" r:id="rId1"/>
    <sheet name="Export Summary" sheetId="2" r:id="rId2"/>
  </sheets>
</workbook>`;

    const workbookRelsXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>
  <Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>`;

    const rootRelsXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>`;

    const contentTypesXml = `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
</Types>`;

    return createZipBuffer([
        { name: '[Content_Types].xml', content: contentTypesXml },
        { name: '_rels/.rels', content: rootRelsXml },
        { name: 'xl/workbook.xml', content: workbookXml },
        { name: 'xl/_rels/workbook.xml.rels', content: workbookRelsXml },
        { name: 'xl/styles.xml', content: stylesXml },
        { name: 'xl/worksheets/sheet1.xml', content: sheet1Xml },
        { name: 'xl/worksheets/sheet2.xml', content: sheet2Xml },
    ]);
}

// ----------------------------------------------------------------------------
// 3. MULTI-PAGE LANDSCAPE %PDF-1.4 REPORT GENERATOR (Zero dependencies)
// ----------------------------------------------------------------------------
function sanitizePdfText(raw) {
    const ascii = cleanCellValue(raw)
        .replace(/₹/g, 'Rs. ')
        .replace(/[•·]/g, '-')
        .replace(/[–—]/g, '-')
        .replace(/[‘’]/g, "'")
        .replace(/[“”]/g, '"')
        .replace(/[^\x20-\x7E]/g, ' ');
    return ascii
        .replace(/\\/g, '\\\\')
        .replace(/\(/g, '\\(')
        .replace(/\)/g, '\\)');
}

function truncateForPdf(text, maxChars) {
    const clean = cleanCellValue(text);
    if (clean.length <= maxChars) return clean;
    if (maxChars <= 3) return clean.slice(0, maxChars);
    return `${clean.slice(0, maxChars - 2)}..`;
}

function buildPdfBuffer({ title = 'GS Health Report', columns = [], rows = [], metadata = {} }) {
    // Landscape A4: 842 x 595 pt
    const pageWidth = 842;
    const pageHeight = 595;
    const marginX = 28;
    const contentWidth = pageWidth - marginX * 2; // 786 pt

    // Select up to 8 key columns for clean PDF readability (preserving order)
    const pdfCols = columns.slice(0, 8);
    const totalWeight = pdfCols.reduce((sum, c) => sum + (c.pdfWeight || 1), 0) || 1;
    const colSpecs = pdfCols.map((c) => {
        const w = (contentWidth * (c.pdfWeight || 1)) / totalWeight;
        return {
            ...c,
            width: w,
            maxChars: Math.max(8, Math.floor((w - 8) / 4.6)),
        };
    });

    const rowHeight = 18;
    const headerBannerHeight = 76;
    const tableHeaderHeight = 22;
    const footerHeight = 28;
    const usableRowsFirstPage = Math.max(1, Math.floor((pageHeight - marginX - headerBannerHeight - tableHeaderHeight - footerHeight - 18) / rowHeight));
    const usableRowsNextPage = Math.max(1, Math.floor((pageHeight - marginX - 36 - tableHeaderHeight - footerHeight - 14) / rowHeight));

    // Paginate rows
    const pageRowSlices = [];
    if (rows.length === 0) {
        pageRowSlices.push([]);
    } else {
        let idx = 0;
        let pageIndex = 0;
        while (idx < rows.length) {
            const cap = pageIndex === 0 ? usableRowsFirstPage : usableRowsNextPage;
            pageRowSlices.push(rows.slice(idx, idx + cap));
            idx += cap;
            pageIndex++;
        }
    }

    const totalPages = pageRowSlices.length;
    const pageStreams = pageRowSlices.map((slice, pIdx) => {
        const cmds = [];
        let cursorY = pageHeight - marginX;

        if (pIdx === 0) {
            // Navy header banner
            cmds.push('0.043 0.169 0.361 rg');
            cmds.push(`${marginX} ${cursorY - 56} ${contentWidth} 56 re f`);

            cmds.push('1 1 1 rg');
            cmds.push(`BT /F2 14 Tf ${marginX + 14} ${cursorY - 24} Td (${sanitizePdfText(`GS HEALTH — ${title}`)}) Tj ET`);
            const subLine = `Category: ${metadata.categoryLabel || title}  |  Total Records: ${rows.length}  |  Date Range: ${metadata.dateRange || 'All Dates'}`;
            cmds.push(`BT /F1 8.5 Tf ${marginX + 14} ${cursorY - 42} Td (${sanitizePdfText(subLine)}) Tj ET`);

            // Filter / metadata strip
            const filterSummary = `Filters -> Status: ${metadata.statusFilter || 'All'} | Doctor: ${metadata.doctorFilter || 'All'} | Clinic: ${metadata.clinicFilter || 'All'} | Generated: ${metadata.generatedAt || new Date().toISOString()}`;
            cmds.push('0.28 0.34 0.42 rg');
            cmds.push(`BT /F1 7.8 Tf ${marginX + 2} ${cursorY - 68} Td (${sanitizePdfText(truncateForPdf(filterSummary, 155))}) Tj ET`);
            cursorY -= headerBannerHeight;
        } else {
            cmds.push('0.043 0.169 0.361 rg');
            cmds.push(`BT /F2 10.5 Tf ${marginX} ${cursorY - 16} Td (${sanitizePdfText(`GS HEALTH — ${title} (Continued)`)}) Tj ET`);
            cursorY -= 30;
        }

        // Table header bar
        cmds.push('0.91 0.94 0.98 rg');
        cmds.push(`${marginX} ${cursorY - tableHeaderHeight} ${contentWidth} ${tableHeaderHeight} re f`);
        cmds.push('0.043 0.169 0.361 rg');
        let colX = marginX;
        for (const col of colSpecs) {
            const label = sanitizePdfText(truncateForPdf(col.label || col.key, col.maxChars));
            cmds.push(`BT /F2 8 Tf ${colX + 4} ${cursorY - 14} Td (${label}) Tj ET`);
            colX += col.width;
        }
        // Header bottom border
        cmds.push('0.78 0.83 0.90 RG 0.6 w');
        cmds.push(`${marginX} ${cursorY - tableHeaderHeight} m ${marginX + contentWidth} ${cursorY - tableHeaderHeight} l S`);
        cursorY -= tableHeaderHeight;

        if (slice.length === 0) {
            cmds.push('0.45 0.50 0.58 rg');
            cmds.push(`BT /F1 9.5 Tf ${marginX + 10} ${cursorY - 22} Td (${sanitizePdfText('No matching records found for the selected export filters.')}) Tj ET`);
        } else {
            for (let r = 0; r < slice.length; r++) {
                const row = slice[r] || {};
                const rowBottom = cursorY - rowHeight;
                if (r % 2 === 1) {
                    cmds.push('0.973 0.980 0.988 rg');
                    cmds.push(`${marginX} ${rowBottom} ${contentWidth} ${rowHeight} re f`);
                }
                cmds.push('0.10 0.14 0.22 rg');
                let cellX = marginX;
                for (const col of colSpecs) {
                    const txt = sanitizePdfText(truncateForPdf(row[col.key], col.maxChars));
                    cmds.push(`BT /F1 7.6 Tf ${cellX + 4} ${rowBottom + 5} Td (${txt}) Tj ET`);
                    cellX += col.width;
                }
                cmds.push('0.90 0.92 0.95 RG 0.4 w');
                cmds.push(`${marginX} ${rowBottom} m ${marginX + contentWidth} ${rowBottom} l S`);
                cursorY = rowBottom;
            }
        }

        // Footer
        const footerY = 16;
        cmds.push('0.45 0.50 0.58 rg');
        cmds.push(`BT /F1 7.5 Tf ${marginX} ${footerY} Td (${sanitizePdfText('GS Health Confidential Admin Report — Sensitive credentials & tokens excluded')}) Tj ET`);
        cmds.push(`BT /F1 7.5 Tf ${pageWidth - marginX - 75} ${footerY} Td (${sanitizePdfText(`Page ${pIdx + 1} of ${totalPages}`)}) Tj ET`);

        return cmds.join('\n');
    });

    // Assemble PDF objects:
    // 1: Catalog, 2: Pages, 3: Helvetica (F1), 4: Helvetica-Bold (F2),
    // then pairs of (Page, ContentStream) starting at 5.
    const objects = [];
    const pageObjNumbers = [];

    for (let i = 0; i < totalPages; i++) {
        pageObjNumbers.push(5 + i * 2);
    }

    objects.push('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
    objects.push(`2 0 obj\n<< /Type /Pages /Kids [${pageObjNumbers.map((n) => `${n} 0 R`).join(' ')}] /Count ${totalPages} >>\nendobj\n`);
    objects.push('3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n');
    objects.push('4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>\nendobj\n');

    for (let i = 0; i < totalPages; i++) {
        const pageNum = 5 + i * 2;
        const streamNum = pageNum + 1;
        const streamBody = pageStreams[i];
        const streamLen = Buffer.byteLength(streamBody, 'utf8');

        objects.push(
            `${pageNum} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pageWidth} ${pageHeight}] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents ${streamNum} 0 R >>\nendobj\n`
        );
        objects.push(
            `${streamNum} 0 obj\n<< /Length ${streamLen} >>\nstream\n${streamBody}\nendstream\nendobj\n`
        );
    }

    let pdf = '%PDF-1.4\n';
    const offsets = [0];
    for (const obj of objects) {
        offsets.push(Buffer.byteLength(pdf, 'utf8'));
        pdf += obj;
    }

    const xrefStart = Buffer.byteLength(pdf, 'utf8');
    pdf += `xref\n0 ${objects.length + 1}\n`;
    pdf += '0000000000 65535 f \n';
    for (let i = 1; i <= objects.length; i++) {
        pdf += `${String(offsets[i]).padStart(10, '0')} 00000 n \n`;
    }
    pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xrefStart}\n%%EOF\n`;

    return Buffer.from(pdf, 'utf8');
}

module.exports = {
    cleanCellValue,
    neutralizeSpreadsheetFormula,
    buildCsvBuffer,
    buildXlsxBuffer,
    buildPdfBuffer,
};


registerLazyModule("utils/exportFormatters", module.exports);
export default module.exports;
