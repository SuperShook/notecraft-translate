// 兼容层：纯模型现在住在 lib/reader/notes/notes_model.dart（W1 从
// hybrid_main.dart 顶部搬出来的，理由见那个文件头）。
//
// 存在的理由只有一个：**这个文件名和它导出的这一串符号不许变**。以前这里
// export 的是 hybrid_main.dart 里的同 11 个符号 —— 留着它，任何还按旧路径
// import 的代码（今天全仓 0 处 importer，但写测试时很容易顺手引用这个短路径）
// 都不会因为搬迁而失效。这里只做 export，不放任何逻辑。
export 'reader/notes/notes_model.dart'
    show
        NotesNote,
        NotesNoteKind,
        NoteTarget,
        NotesTree,
        bookIdFor,
        tocIdFor,
        userIdFor,
        stableLabelKey,
        noteLabelOf,
        notesHeaderText,
        notesRepinOnBookSwitch;
