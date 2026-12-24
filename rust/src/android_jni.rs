use jni::objects::{JByteArray, JClass, JString};
use jni::sys::{jlong, jstring};
use jni::JNIEnv;

use crate::api::{ingest_sms_for_notification, run_jni_safe_json};
use crate::error::CoreError;
use crate::sms::RawSms;

#[no_mangle]
pub extern "system" fn Java_com_heshanj_mudal_NativeSmsBridge_ingestSmsBatchJson<'local>(
    mut env: JNIEnv<'local>,
    _class: JClass<'local>,
    db_path: JString<'local>,
    db_key: JByteArray<'local>,
    batch_json: JString<'local>,
    now_ms: jlong,
) -> jstring {
    let json = run_jni_safe_json(|| {
        let db_path_str: String = env
            .get_string(&db_path)
            .map_err(|e| CoreError::InvalidInput(format!("invalid dbPath string: {e}")))?
            .into();
        let key_bytes = env
            .convert_byte_array(&db_key)
            .map_err(|e| CoreError::InvalidInput(format!("invalid dbKey bytes: {e}")))?;
        let batch_str: String = env
            .get_string(&batch_json)
            .map_err(|e| CoreError::InvalidInput(format!("invalid batchJson string: {e}")))?
            .into();
        let batch: Vec<RawSms> = serde_json::from_str(&batch_str)
            .map_err(|e| CoreError::Parse(format!("invalid batchJson payload: {e}")))?;

        let result = ingest_sms_for_notification(&db_path_str, &key_bytes, &batch, now_ms)?;
        serde_json::to_string(&result)
            .map_err(|e| CoreError::Parse(format!("failed to serialize result: {e}")))
    });

    let _ = env.exception_clear();
    match env.new_string(&json) {
        Ok(s) => s.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}
