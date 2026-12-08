import { dict, type Language } from './dict';
import copy from './seo-pages.json';

export const syntaxCopy = copy.syntax;
export const everythingCopy = copy.everything;
export const referenceCopy = {
  zh: { syntax: '搜索语法', everything: 'Mac 上的 Everything', allSyntax: '查看全部语法', analytics: '本站使用不带 Cookie 的匿名访问统计。', query: '输入', meaning: '意思', key: '按键', action: '作用', copy: '拷贝', copied: '已拷贝', copyFailed: '未能拷贝，请选中文字拷贝。' },
  en: { syntax: 'Search Syntax', everything: 'Everything for Mac', allSyntax: 'See all syntax', analytics: 'This site uses anonymous, cookie-free analytics.', query: 'Type', meaning: 'Meaning', key: 'Key', action: 'Action', copy: 'Copy', copied: 'Copied', copyFailed: 'Could not copy. Select the text to copy it.' },
};

// Keep the landing examples authoritative and extend them with the README reference.
export function syntaxRows(lang: Language): { queries: string[]; meaning: string }[] {
  const examples = dict[lang].syntax;
  return [
    { queries: [examples[0][0]], meaning: examples[0][1] },
    { queries: ['wendang'], meaning: lang === 'zh' ? '拼音首字母或全拼，能找到「文档」' : 'Pinyin initials or full pinyin, finds 文档' },
    { queries: ['foo bar'], meaning: lang === 'zh' ? '同时包含 foo 和 bar' : 'Contains both foo and bar' },
    { queries: ['foo | bar'], meaning: lang === 'zh' ? '包含 foo 或 bar' : 'Contains foo or bar' },
    ...examples.slice(1, 4).map(([query, meaning]) => ({ queries: [query], meaning })),
    { queries: ['ext:pdf;docx', 'ext:pdf,docx'], meaning: lang === 'zh' ? '按扩展名' : 'By extension' },
    { queries: ['noext:'], meaning: lang === 'zh' ? '查找无扩展名的文件，如 Makefile' : 'Files without an extension, such as Makefile' },
    { queries: ['kind:image'], meaning: lang === 'zh' ? '按类型：folder、app、doc、image、video、audio、code、archive' : 'By kind: folder, app, doc, image, video, audio, code, archive' },
    { queries: ['file:', 'folder:'], meaning: lang === 'zh' ? '只要文件，或只要文件夹' : 'Files only, or folders only' },
    { queries: ['size:>10mb', 'size:1mb..5mb'], meaning: lang === 'zh' ? '按大小' : 'By size' },
    { queries: ['dm:today', 'dm:week', 'dm:2026-10-01'], meaning: lang === 'zh' ? '按修改时间' : 'By modification date' },
    { queries: ['regex:^IMG_\\d+'], meaning: lang === 'zh' ? '正则表达式' : 'Regular expressions' },
    { queries: [examples[4][0]], meaning: examples[4][1] },
  ];
}

export const keyboardRows: Record<Language, [string, string][]> = {
  zh: [
    ["⌘Space", "唤起搜索（默认）"],
    ["⇧⌘F", "⌘Space 注册失败时的临时备用键"],
    ["⌘0…4", "切换全部、应用、文件、系统设置和剪贴板"],
    ["Tab / ⇧Tab", "在当前层级内循环"],
    ["⌥↓ / ⌥↑", "在「文件」中进入类型筛选 / 返回搜索范围。Esc 也可返回。"],
    ["⌥⌘1…9", "选择文件类型"],
    ["Return", "执行所选结果，如打开、复制计算结果或粘贴剪贴板条目"],
    ["⌘Return", "在访达中显示所选文件"],
    ["⌘Y", "快速查看文件或预览剪贴板条目"],
    ["⌘C", "复制选中的搜索词或当前结果"],
    ["⌥⌘C", "复制文件路径"],
    ["⇧⌘C", "复制文件名"],
    ["⌘⌫", "清空搜索框。文件或剪贴板条目可从右键菜单删除。"],
    ["⌘K", "清空搜索框并继续输入"],
    ["⌘/", "查看搜索语法"],
    ["⌘⇧4 / ⌃⇧⌘4", "截图并编辑 / 截图后直接复制"],
  ],
  en: [
    ["⌘Space", "Open search (default)"],
    ["⇧⌘F", "Temporary fallback if ⌘Space cannot register"],
    ["⌘0…4", "Switch All, Apps, Files, System Settings, and Clipboard scopes"],
    ["Tab / ⇧Tab", "Cycle within the current level"],
    ["⌥↓ / ⌥↑", "Enter file types in Files / return to search scopes. Esc also returns."],
    ["⌥⌘1…9", "Select a file type"],
    ["Return", "Run the selected result, such as opening a file, copying a calculation, or pasting a clipboard entry"],
    ["⌘Return", "Reveal the selected file in Finder"],
    ["⌘Y", "Quick Look a file or preview a clipboard entry"],
    ["⌘C", "Copy selected query text or the current result"],
    ["⌥⌘C", "Copy a file path"],
    ["⇧⌘C", "Copy a file name"],
    ["⌘⌫", "Clear the search field. Use the context menu to delete a file or clipboard entry."],
    ["⌘K", "Clear the search field and keep typing"],
    ["⌘/", "Open the search syntax reference"],
    ["⌘⇧4 / ⌃⇧⌘4", "Capture and edit / capture and copy"],
  ],
};
