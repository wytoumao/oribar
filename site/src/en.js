// Every English word on the site. Apps, files and dates in `launcher` are made up.
const R = require('./release.js');
const { app, file, command, layout, site } = require('./samples.js')({
  path: 'Path', version: 'Version', created: 'Created', opened: 'Last Opened', modified: 'Modified', keyword: 'Keyword', confirm: 'Confirmation', yes: 'Yes', no: 'No', command: 'System Command',
});

module.exports = {
  lang: 'en', path: '/en/', locale: 'en_US', pictures: 'en',
  other: { lang: 'zh-Hans', path: '/', name: '中文' },

  page: {
    title: 'Oribar: a free, open-source launcher for Mac',
    description: 'Oribar is a free, open-source macOS launcher with pinyin search, clipboard history, screenshot markup, text recognition, translation and a local encrypted vault.',
    navLabel: 'On this page', navPinyin: 'Pinyin search', navTools: 'Tools', navVault: 'Vault', navNetwork: 'Network use', navInstall: 'Install', get: 'Download',

    heroHead: '<span>Everyday Mac tools,</span> <span>folded into one app</span>',
    heroText: `A launcher, clipboard history, screenshot markup, text recognition, translation and an encrypted vault. Written in native Swift, free and open source, a ${R.size} download.`,
    getVersion: `Download ${R.version}`, copyLink: 'Copy link to open on a Mac', viewSource: 'View source',
    heroNote: 'Needs Apple silicon and macOS 14 or later. macOS blocks the first launch. <a href="#install">See how to allow it</a>.',
    foldLabel: 'A practice sheet with the character 羽, feather, folds into a bird. Press to unfold it, press again to fold it back.',

    tryHead: 'You can type in this launcher',
    tryText: 'Once Oribar is installed, <kbd>⌥ Space</kbd> opens it<span class="has-keys">. It works on this page too</span>. The apps and files are samples. Pinyin is matched the way the app does it.',
    firstLabel: 'Which results come first', firstApp: 'Apps', firstDoc: 'Files', inputLabel: 'Type here to search', inputHint: 'Search apps, files and commands, or type a sum', demoNote: 'Web demo', resultsLabel: 'Search results',

    pinyinHead: '<span>Find Chinese names</span> <span>by their pinyin initials</span>',
    pinyinText: 'Full pinyin, initials or a mix all work. Characters with two readings match either one: 重庆 answers to <code>cq</code> and <code>zq</code>, 银行 to <code>yh</code> and <code>yx</code>. Searching 50,000 files for <code>wyy</code> took 21 ms <small>(M4 Mac mini, 1.0.6)</small>.',
    pinyinKeys: 'Try another spelling',

    toolsHead: 'Open a tool with a shortcut',
    toolsText: 'These are the defaults. You can change them in Settings.',
    toolsMore: 'There is also screen recording <kbd>⇧⌥R</kbd> (MP4 or GIF), a search for the current app’s menus <kbd>⌥M</kbd>, and a shelf for things you drag <kbd>⇧⌘D</kbd>.',

    vaultHead: '<span>Passwords and keys,</span> <span>locked on this Mac</span>',
    vaultText: 'Press <kbd>⌥K</kbd> to open it. No account, no sync.',
    vaultLockedAlt: 'The locked vault: entry names are listed on the left, and the right side asks for Touch ID or the master password.',
    vaultOpenAlt: 'The unlocked vault: username, password, address and notes. The password is shown as dots with a copy button beside it. The contents are samples.',
    vaultSwitch: 'Which side of the vault to show', vaultLocked: 'Locked', vaultOpen: 'Unlocked',

    networkHead: 'When it goes online',
    networkText: 'Search, clipboard, screenshots, text recognition, recording, notes and the vault stay offline. There is no account, no analytics and no automatic update check. Only these send anything out.',
    networkDo: 'What you do', networkSent: 'What is sent', networkTo: 'Where it goes',

    installHead: 'Install',
    installText: 'You need a Mac with Apple silicon and macOS 14 or later. There is no download for Intel Macs yet.',
    getFile: `Download ${R.file}`, buildText: 'Or build it yourself:', copy: 'Copy',

    logHead: 'Recent updates', logAll: 'Full changelog',

    endHead: 'Oribar is free and open source', copyShort: 'Copy link', licence: 'Oribar (折羽, “folded feather”), open source under GPL-3.0',
    footSource: 'Source', footIssues: 'Report a problem', footSecurity: 'Security',

    missTitle: 'Page not found - Oribar', missHead: 'There is no such page', missText: 'The address may be mistyped, or the page has moved.', missLink: 'Go to the home page',
  },

  chips: [['vsc', 'an app by its initials'], ['wyy', 'a Chinese name by pinyin'], ['128*6.5', 'a quick sum'], ['lock', 'a system command'], ['left', 'a window layout']],
  spellings: [
    ['wyy', 'Three initials match the first three characters.'], ['wangyiyun', 'Full pinyin works.'], ['yinyue', 'You can start in the middle of the name.'],
    ['网易y', 'Characters and pinyin can be mixed.'], ['wyyyl', '乐 is read yuè or lè. Both match.'],
  ],
  vault: [
    ['Encrypted on disk', 'AES-256-GCM, with a master password that goes through 600,000 rounds of PBKDF2.'],
    ['Unlocks with Touch ID', 'You type the master password again every 14 days. Left alone, the vault locks itself after 15 minutes.'],
    ['Clears what you copy', 'A copied password stays out of Oribar’s clipboard history and is cleared from the clipboard after 30 seconds.'],
    ['Nobody can reset the master password', 'If you forget it, the vault stays shut. To move to another Mac, export an encrypted backup.'],
  ],
  network: {
    sent: 'Sent', to: 'To',
    rows: [
      ['Translate text or a screenshot', 'the text to translate', 'Google Translate’s public endpoint by default. Any other service you turn on gets the text too'],
      ['AI chat', 'your messages', 'the provider you set up. It does nothing without a key'],
      ['Look up an IP address', 'the IP address', 'ipwho.is'],
      ['Web search', 'your search words', 'your browser opens the search engine you picked'],
    ],
  },
  steps: [
    ['Drag it to Applications', 'Open the DMG you downloaded and drag Oribar in.'],
    ['Open it once, then allow it', 'macOS blocks it because Apple has not notarized this app. Go to System Settings → Privacy & Security, scroll down and click Open Anyway.'],
    ['Grant two permissions', 'Accessibility lets Oribar paste into other apps and move windows. Screen Recording is for screenshots, text recognition and recording. macOS asks when you first need them.'],
  ],
  log: [
    ['1.0.7', '2026-12-27', 'December 27, 2026', [
      'Looking up an IP address works again. Type <code>ip</code> and any public address, then press Tab.',
      'When Tab or Return opens a list in the launcher, such as the processes behind <code>kill</code>, you can type to filter it. It no longer drops back into a normal search.']],
    ['1.0.6', '2026-12-20', 'December 20, 2026', [
      'The launcher keeps up with the pointer when you drag it. On a 60 Hz display the window now trails by 2.5 ms instead of 17 ms (median). Guide lines no longer flash across the screen.',
      'The download is signed with a new certificate. If you upgrade from 1.0.4 or earlier, you have to grant the permissions once more.']],
    ['1.0.5', '2026-12-19', 'December 19, 2026', ['Double-clicking a clipboard item without the paste permission now tells you why and asks for it. Launch at Login really works now.']],
  ],

  tools: {
    clipboard: ['Clipboard history', '', 'Text, images, files, links and colors, kept for 60 days by default. ⌘1 to ⌘9 pastes one directly. The sequential pasteboard pastes several in a row, which helps with forms.', 'The clipboard history window lists the last nine things copied, each with a number in front. The contents are samples.', 'The sequential pasteboard holds a name, a phone number and an address. The contents are samples.'],
    shot: ['Screenshot markup', '', 'Arrows, numbers, a highlighter, mosaic and text. Press Return to copy, or pin the picture to the desktop.', 'Markup on a trail map: three numbers, an arrow and the note “Meet here”. Dots cover the phone number, and the markup toolbar is below.'],
    cutout: ['Background removal', 'in screenshots', 'One click keeps the subject and makes the background transparent. It uses the recognition built into macOS and stays offline.', 'The background removal window: the original on the left, a transparent background on the right with only a paper bird left.'],
    ocr: ['Text recognition', '', 'Frame a picture and copy the text in it. QR codes work too. It runs on your Mac, offline.', 'The text recognition window: a photo of a tea house menu on the left, the recognized text on the right.'],
    'shot-translate': ['Screenshot translation', '', 'Frame what you can’t read. The translation goes right on top of the picture.', 'The screenshot translation window: a park sign in Chinese now reads “Please don’t feed the birds”.'],
    translate: ['Translation', '', 'Uses Google Translate’s public endpoint by default. Add DeepL, Youdao, Tencent, Baidu or Caiyun with your own key and you get all their translations at once.', 'The translation window: a Chinese sentence about the last ferry above, its English translation below. The contents are samples.'],
    snippets: ['Snippets', '', 'Save text you use often and find it by keyword. A snippet can hold the date, the clipboard and a cursor position.', 'The snippets window: a template for meeting notes, with a menu for inserting input fields, dates and the clipboard.'],
    notes: ['Notes', '', 'A small Markdown window for quick notes, saved on your Mac.', 'The notes window: a to-do list for a Saturday hike. The contents are samples.'],
    chat: ['AI chat', '', 'Works with your own key for DeepSeek, OpenAI or a compatible service.', 'The AI chat window: the Regex Generator is asked for a pattern that matches dates. The contents are samples.'],
    layouts: ['Window layouts', 'type “window”', 'Type window in the launcher and pick from 33 layouts for the window in front. Click a small square to try one.', 'Window layouts'],
  },
  layouts: ['Left Half', 'Right Half', 'Top Half', 'Bottom Half', 'Top Left', 'Top Right', 'Bottom Left', 'Bottom Right', 'First Third', 'Center Third', 'Last Third', 'First Two Thirds', 'Last Two Thirds', 'First Three Quarters', 'Last Three Quarters', 'Top Three Quarters', 'Bottom Three Quarters', 'First Four Fifths', 'Last Four Fifths', 'Top Four Fifths', 'Bottom Four Fifths', 'Maximize', 'Almost Maximize', 'Center', 'Top Center', 'Left Center', 'Bottom Center', 'Right Center', 'Larger', 'Smaller'],

  // Words page.js shows while the page is in use. {x} is filled in there.
  ui: {
    copied: 'Copied', copyFailed: 'Couldn’t copy, please select it yourself',
    empty: 'Type a few letters, for example vsc, wyy or 128*6.5.',
    put: 'Copied {x}', putFailed: 'The browser blocked copying. It works in the app',
    dark: 'Dark now. Press again to switch back', light: 'Light again',
    open: 'A web page can’t open {x}. In the app, Return does', run: 'A web page can’t control your Mac. In the app, Return runs {x}', window: 'A web page can’t move windows. In the app, Return does', later: '{x} works once Oribar is installed',
    tour: ['128*6.5', 'lock', 'left', 'vsc'],
  },

  launcher: {
    t: {
      groups: { app: 'Apps & Extensions', doc: 'Documents', web: 'Default Search' },
      searchWith: 'Search {name} for "{q}"', uppercase: 'Uppercase Numeral',
      actions: {
        app: [['open', 'open', 'Open'], ['new', 'docplus', 'New Document'], ['finder', 'folder', 'Show in Finder'], ['path', 'link', 'Copy Path'], ['info', 'info', 'Get Info']],
        file: [['open', 'open', 'Open'], ['copy', 'copy', 'Copy'], ['finder', 'folder', 'Show in Finder'], ['path', 'link', 'Copy Path'], ['info', 'info', 'Get Info']],
        command: [['run', 'play', 'Execute']],
        window: [['run', 'window', 'Apply Layout']],
        calc: [['copy-result', 'copy', 'Copy Result'], ['copy-rmb', 'yen', 'Copy Chinese RMB'], ['copy-formula', 'equal', 'Copy Formula']],
        web: [['go', 'open', 'Open Link'], ['copy-url', 'copy', 'Copy Link']],
        site: [['go', 'open', 'Open']],
      },
    },
    web: [
      { name: 'Google', url: 'https://www.google.com/search?q=' },
      { name: 'Baidu', url: 'https://www.baidu.com/s?wd=' },
      { name: 'Bing', url: 'https://www.bing.com/search?q=' },
    ],
    items: [
      app('Visual Studio Code', '', 'V', 'sky', 'Visual Studio Code', 'Development · 410 MB', ['1.108', '2026/10/03 17:22', '2026/12/25 10:05']),
      app('Safari', '', 'S', 'sky', 'Safari', 'Utilities · 16 MB', ['20.1', '2026/09/15 08:00', '2026/12/25 10:31']),
      app('Xcode', '', 'X', 'sky', 'Xcode', 'Development · 3.4 GB', ['27.2', '2026/12/02 11:11', '2026/12/25 09:58']),
      app('Notes', '', 'N', 'amber', 'Notes', 'Productivity · 41 MB', ['4.13', '2026/09/15 08:00', '2026/12/25 08:12']),
      app('Calendar', '', 'C', 'red', 'Calendar', 'Productivity · 36 MB', ['16.0', '2026/09/15 08:00', '2026/12/25 08:30']),
      app('Photos', '', 'P', 'amber', 'Photos', 'Photography · 58 MB', ['11.0', '2026/09/15 08:00', '2026/12/20 19:03']),
      app('Maps', '', 'M', 'green', 'Maps', 'Navigation · 63 MB', ['4.0', '2026/09/15 08:00', '2026/12/23 18:45']),
      app('Mail', '', 'M', 'sky', 'Mail', 'Productivity · 48 MB', ['16.0', '2026/09/15 08:00', '2026/12/25 09:02']),
      app('System Settings', '', 'S', 'ink', 'System Settings', 'Utilities · 12 MB', ['15.0', '2026/09/15 08:00', '2026/12/22 14:09']),
      app('Terminal', '', 'T', 'ink', 'Terminal', 'Utilities · 11 MB', ['2.15', '2026/09/15 08:00', '2026/12/25 10:02']),
      app('Music', '', 'M', 'red', 'Music', 'Music · 84 MB', ['1.6', '2026/09/15 08:00', '2026/11/30 22:10']),
      app('网易云音乐', 'wang yi yun yin yue/le', '网', 'red', 'NeteaseMusic', 'Music · 218.4 MB', ['3.0.8', '2026/08/18 15:57', '2026/12/24 21:16']),
      app('微信', 'wei xin', '微', 'green', 'WeChat', 'Social · 612 MB', ['4.1.2', '2026/09/02 10:20', '2026/12/25 09:41']),

      file('vsc-settings-backup.json', '', 'V', 'sky', '~/Documents/Backups', 'JSON · 6 KB', '2026/12/11 20:05'),
      file('Locksmith receipt.pdf', '', 'L', 'red', '~/Documents/Receipts', 'PDF document · 312 KB', '2026/11/06 09:12'),
      file('Left luggage ticket.pdf', '', 'L', 'red', '~/Documents/Travel', 'PDF document · 96 KB', '2026/12/18 22:40'),
      file('Trail map.png', '', 'T', 'green', '~/Desktop', 'PNG image · 880 KB', '2026/12/25 10:12', { image: 'map' }),
      file('Packing list.pdf', '', 'P', 'red', '~/Desktop', 'PDF document · 96 KB', '2026/12/25 10:20'),
      file('Meeting notes 12-18.md', '', 'M', 'sky', '~/Documents/Work', 'Markdown document · 7 KB', '2026/12/18 17:30'),
      file('Quote final.numbers', '', 'Q', 'green', '~/Documents/Work', 'Numbers spreadsheet · 640 KB', '2026/12/24 18:52'),
      file('Lock screen wallpaper.png', '', 'L', 'teal', '~/Pictures', 'PNG image · 5.1 MB', '2026/10/30 23:11'),
      file('五一游玩计划.md', 'wu yi you wan ji hua', '五', 'sky', '~/Documents/Travel', 'Markdown document · 4 KB', '2026/12/18 22:40'),
      file('重庆行程.pages', 'chong/zhong qing xing/hang cheng', '重', 'amber', '~/Documents/Travel', 'Pages document · 1.2 MB', '2026/12/11 20:05'),
      file('银行流水 11 月.pdf', 'yin hang/xing liu shui yue', '银', 'red', '~/Documents/Receipts', 'PDF document · 208 KB', '2026/12/01 08:20'),

      command('Lock Screen', '', '', 'lockscreen', 'lock', true),
      command('Switch Dark Mode', '', '', 'switchdarkmode', 'half', false),
      command('Empty Trash', '', '', 'emptytrash', 'trash', true),
      command('Screen Saver', '', '', 'screensaver', 'display', false),
      command('Restart', '', '', 'restart', 'restart', true),
      command('Clean Screen & Keyboard', '', '', 'cleanscreen', 'keyboard', false),
      command('Toggle Volume Mute', '', '', 'mute', 'mute', false),

      layout('Left Half', 'left-half', [0, 0, 0.5, 1], ['window']),
      layout('Right Half', 'right-half', [0.5, 0, 0.5, 1], ['window']),
      layout('Top Left', 'top-left', [0, 0, 0.5, 0.5], ['window']),
      layout('First Two Thirds', 'first-two-thirds', [0, 0, 0.6667, 1], ['window']),
      layout('Maximize', 'maximize', [0, 0, 1, 1], ['window']),
      layout('Center', 'center', [0.2, 0.18, 0.6, 0.64], ['window']),

      site('download', `Download Oribar ${R.version}`, '', ['download', 'dl'], `${R.file} · ${R.size}`, 'Needs Apple silicon and macOS 14 or later', R.dmg),
      site('install', 'How to install', '', ['install'], 'On this page', 'The first launch takes one extra click', '#install'),
      site('network', 'When it goes online', '', ['privacy', 'network'], 'On this page', 'One table with all of it', '#network'),
      site('source', 'Oribar source code', '', ['github'], 'github.com/wytoumao/oribar', 'Open source under GPL-3.0', R.repo),
    ],
  },
};
