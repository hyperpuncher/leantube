#+build linux:android
package http

import "core:c"
import "core:strings"
import "core:sys/android"

Failure :: enum {
	Invalid_Request = 1,
	Transport       = 2,
	Not_Initialized = 3,
}
Error :: union #shared_nil {
	Failure,
}
Client :: struct {
	opened: bool,
}
Response :: struct {
	status: c.long,
	body:   [dynamic]u8,
}

@(private = "file")
android_jvm: ^android.JavaVM
@(private = "file")
android_http_class: android.jclass
@(private = "file")
android_string_class: android.jclass
@(private = "file")
android_http_request_method: android.jmethodID

// Cache the JavaVM and LeanTubeHttp class on the SDL main thread (which has
// the app ClassLoader) before any native worker threads perform HTTP requests.
init_android :: proc(env: ^android.JNIEnv) -> bool {
	if env == nil {return false}
	if env->GetJavaVM(&android_jvm) != android.JNI_OK || android_jvm == nil {return false}

	http_cls := env->FindClass("org/hyperpuncher/leantube/LeanTubeHttp")
	if http_cls == nil || env->ExceptionCheck() != 0 {
		env->ExceptionClear()
		return false
	}
	defer env->DeleteLocalRef(http_cls)

	str_cls := env->FindClass("java/lang/String")
	if str_cls == nil || env->ExceptionCheck() != 0 {
		env->ExceptionClear()
		return false
	}
	defer env->DeleteLocalRef(str_cls)

	method := env->GetStaticMethodID(
		http_cls,
		"request",
		"(Ljava/lang/String;Ljava/lang/String;[Ljava/lang/String;IZ)[B",
	)
	if method == nil || env->ExceptionCheck() != 0 {
		env->ExceptionClear()
		return false
	}

	android_http_class = android.jclass(env->NewGlobalRef(http_cls))
	android_string_class = android.jclass(env->NewGlobalRef(str_cls))
	android_http_request_method = method
	return android_http_class != nil && android_string_class != nil
}

close_android :: proc(env: ^android.JNIEnv) {
	if env != nil {
		if android_http_class != nil {
			env->DeleteGlobalRef(android_http_class)
		}
		if android_string_class != nil {
			env->DeleteGlobalRef(android_string_class)
		}
	}
	android_http_class = nil
	android_string_class = nil
	android_http_request_method = nil
	android_jvm = nil
}

open :: proc(ca_file: string = "") -> (client: Client, error: Error) {
	_ = ca_file
	if android_jvm == nil || android_http_class == nil || android_http_request_method == nil {
		return {}, Failure.Not_Initialized
	}
	return Client{opened = true}, nil
}

close :: proc(client: ^Client) {
	client^ = {}
}

@(private = "file")
jni_env_for_thread :: proc() -> (env: ^android.JNIEnv, attached: bool) {
	if android_jvm == nil {return nil, false}
	raw_env: rawptr
	status := android_jvm->GetEnv(&raw_env, android.JNI_VERSION_1_6)
	if status == android.JNI_OK {
		return cast(^android.JNIEnv)raw_env, false
	}
	if status == android.JNI_EDETACHED {
		if android_jvm->AttachCurrentThread(&env, nil) == android.JNI_OK && env != nil {
			return env, true
		}
	}
	return nil, false
}

request :: proc(
	client: ^Client,
	url: string,
	post_body: Maybe(string) = nil,
	headers: []string = nil,
	timeout_ms: c.long = 15000,
	follow_redirects: bool = false,
) -> (
	response: Response,
	error: Error,
) {
	if !client.opened || !strings.has_prefix(url, "https://") || timeout_ms <= 0 {
		return {}, Failure.Invalid_Request
	}
	if follow_redirects {
		if post_body != nil {return {}, Failure.Invalid_Request}
		for header in headers {
			colon := strings.index_byte(header, ':')
			if colon > 0 &&
			   (strings.equal_fold(header[:colon], "Authorization") ||
					   strings.equal_fold(header[:colon], "Cookie")) {
				return {}, Failure.Invalid_Request
			}
		}
	}
	env, attached := jni_env_for_thread()
	if env == nil {return {}, Failure.Not_Initialized}
	defer if attached {
		_ = android_jvm->DetachCurrentThread()
	}

	url_cstr := strings.clone_to_cstring(url)
	defer delete(url_cstr)
	j_url := env->NewStringUTF(url_cstr)
	if j_url == nil {
		env->ExceptionClear()
		return {}, Failure.Transport
	}
	defer env->DeleteLocalRef(j_url)

	j_body: android.jstring
	if body_str, has_body := post_body.?; has_body {
		body_cstr := strings.clone_to_cstring(body_str)
		defer delete(body_cstr)
		j_body = env->NewStringUTF(body_cstr)
		if j_body == nil {
			env->ExceptionClear()
			return {}, Failure.Transport
		}
	}
	defer if j_body != nil {env->DeleteLocalRef(j_body)}

	j_headers := env->NewObjectArray(android.jsize(len(headers)), android_string_class, nil)
	if j_headers == nil {
		env->ExceptionClear()
		return {}, Failure.Transport
	}
	defer env->DeleteLocalRef(j_headers)

	for header, i in headers {
		h_cstr := strings.clone_to_cstring(header)
		j_h := env->NewStringUTF(h_cstr)
		delete(h_cstr)
		if j_h == nil {
			env->ExceptionClear()
			return {}, Failure.Transport
		}
		env->SetObjectArrayElement(j_headers, android.jsize(i), j_h)
		env->DeleteLocalRef(j_h)
	}

	args := [5]android.jvalue {
		{l = j_url},
		{l = j_body},
		{l = j_headers},
		{i = android.jint(timeout_ms)},
		{z = follow_redirects ? 1 : 0},
	}
	raw_result := env->CallStaticObjectMethodA(
		android_http_class,
		android_http_request_method,
		&args[0],
	)
	if env->ExceptionCheck() != 0 {
		env->ExceptionClear()
		if raw_result != nil {env->DeleteLocalRef(raw_result)}
		return {}, Failure.Transport
	}
	if raw_result == nil {return {}, Failure.Transport}
	defer env->DeleteLocalRef(raw_result)

	arr := android.jbyteArray(raw_result)
	total := int(env->GetArrayLength(arr))
	if total < 4 {return {}, Failure.Transport}

	header_bytes: [4]u8
	env->GetByteArrayRegion(arr, 0, 4, cast(^android.jbyte)&header_bytes[0])
	if env->ExceptionCheck() != 0 {
		env->ExceptionClear()
		return {}, Failure.Transport
	}
	status := i32(
		(u32(header_bytes[0]) << 24) |
		(u32(header_bytes[1]) << 16) |
		(u32(header_bytes[2]) << 8) |
		u32(header_bytes[3]),
	)
	if status <= 0 {return {}, Failure.Transport}

	body_len := total - 4
	body := make([dynamic]u8, body_len)
	if body_len > 0 {
		env->GetByteArrayRegion(
			arr,
			4,
			android.jsize(body_len),
			cast(^android.jbyte)raw_data(body),
		)
		if env->ExceptionCheck() != 0 {
			env->ExceptionClear()
			delete(body)
			return {}, Failure.Transport
		}
	}
	return Response{status = c.long(status), body = body}, nil
}
