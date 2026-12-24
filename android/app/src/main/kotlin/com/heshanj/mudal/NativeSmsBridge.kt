package com.heshanj.mudal

object NativeSmsBridge {
    init {
        System.loadLibrary("moneyyyy_core")
    }

    @JvmStatic
    external fun ingestSmsBatchJson(
        dbPath: String,
        dbKey: ByteArray,
        batchJson: String,
        nowMs: Long,
    ): String
}
