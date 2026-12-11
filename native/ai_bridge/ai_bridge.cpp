#include "ai_bridge.hpp"

#include "ggml-backend.h"
#include "llama.h"

#include <algorithm>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

namespace vexmail::ai {

namespace {

std::once_flag g_llama_init_once;

void silent_log_cb(enum ggml_log_level /*level*/, const char* /*text*/, void* /*user_data*/) {
    // Suppress noisy llama.cpp stderr output inside desktop/webmail app.
}

void ensure_llama_backend_init() {
    std::call_once(g_llama_init_once, []() {
        llama_log_set(silent_log_cb, nullptr);
        llama_backend_init();
    });
}

// Strict GBNF grammar: category + reason first (short chain-of-thought), then spam & importance 0..100.
constexpr const char* TRIAGE_GBNF = R"GBNF(
root   ::= "{" ws "\"category\":" ws cat "," ws "\"reason\":" ws reason "," ws "\"spam\":" ws pct "," ws "\"importance\":" ws pct "}" ws
cat    ::= "\"focus\"" | "\"feed\"" | "\"screener\"" | "\"junk\""
pct    ::= "100" | [1-9] [0-9] | [0-9]
reason ::= "\"" [^\r\n"\\]{3,90} "\""
ws     ::= [ \t\n]*
)GBNF";

std::string format_chat_prompt(
    const llama_model* model,
    const std::string& system_prompt,
    const std::string& user_prompt
) {
    const char* tmpl = llama_model_chat_template(model, nullptr);
    llama_chat_message msgs[2] = {
        {"system", system_prompt.c_str()},
        {"user", user_prompt.c_str()},
    };

    if (tmpl != nullptr && tmpl[0] != '\0') {
        int32_t needed = llama_chat_apply_template(tmpl, msgs, 2, true, nullptr, 0);
        if (needed > 0) {
            std::string formatted(static_cast<size_t>(needed), '\0');
            int32_t written = llama_chat_apply_template(tmpl, msgs, 2, true, formatted.data(), needed + 1);
            if (written > 0) {
                formatted.resize(static_cast<size_t>(written));
                if (std::strstr(tmpl, "<think>") != nullptr) {
                    formatted += "<think>\n\n</think>\n";
                }
                return formatted;
            }
        }
    }

    // Fallback ChatML formatting if the GGUF has no embedded chat template.
    std::string out;
    out.reserve(system_prompt.size() + user_prompt.size() + 128);
    out += "<|im_start|>system\n";
    out += system_prompt;
    out += "<|im_end|>\n<|im_start|>user\n";
    out += user_prompt;
    out += "<|im_end|>\n<|im_start|>assistant\n";
    return out;
}

ggml_backend_dev_t pick_device_for_mode(int32_t compute_mode) {
    if (compute_mode == 0) {
        return nullptr; // CPU only
    }

    ggml_backend_dev_t first_dgpu = nullptr;
    ggml_backend_dev_t first_igpu = nullptr;

    const size_t n = ggml_backend_dev_count();
    for (size_t i = 0; i < n; ++i) {
        ggml_backend_dev_t dev = ggml_backend_dev_get(i);
        if (dev == nullptr) continue;
        enum ggml_backend_dev_type dtype = ggml_backend_dev_type(dev);
        if (dtype == GGML_BACKEND_DEVICE_TYPE_GPU && first_dgpu == nullptr) {
            first_dgpu = dev;
        } else if (dtype == GGML_BACKEND_DEVICE_TYPE_IGPU && first_igpu == nullptr) {
            first_igpu = dev;
        }
    }

    if (compute_mode == 1) {
        // Efficiency: prefer integrated GPU, fallback to discrete GPU (e.g. unified Metal), then CPU.
        return first_igpu != nullptr ? first_igpu : first_dgpu;
    }
    // Performance (2): prefer discrete GPU, fallback to integrated GPU, then CPU.
    return first_dgpu != nullptr ? first_dgpu : first_igpu;
}

std::string device_label(ggml_backend_dev_t dev) {
    if (dev == nullptr) {
        return "CPU";
    }
    const char* desc = ggml_backend_dev_description(dev);
    if (desc != nullptr && desc[0] != '\0') {
        return std::string(desc);
    }
    const char* name = ggml_backend_dev_name(dev);
    if (name != nullptr && name[0] != '\0') {
        return std::string(name);
    }
    return "GPU";
}

} // namespace

struct Engine::Impl {
    std::mutex mu;
    llama_model* model = nullptr;
    llama_context* ctx = nullptr;
    std::string loaded_path;
    std::string active_dev = "CPU";
    std::string mode_desc_buf;
    std::string err;
    std::string last_output;
    uint32_t n_ctx = 2048;

    void reset_unlocked() {
        if (ctx != nullptr) {
            llama_free(ctx);
            ctx = nullptr;
        }
        if (model != nullptr) {
            llama_model_free(model);
            model = nullptr;
        }
        loaded_path.clear();
        active_dev = "CPU";
        last_output.clear();
    }
};

Engine::Engine() : impl_(new Impl()) {
    ensure_llama_backend_init();
}

Engine::~Engine() {
    unload();
    delete impl_;
    impl_ = nullptr;
}

bool Engine::load_model(const uint8_t* gguf_path_c, EngineConfig cfg) {
    std::lock_guard<std::mutex> lock(impl_->mu);
    impl_->reset_unlocked();
    impl_->err.clear();

    std::string gguf_path = gguf_path_c != nullptr ? std::string(reinterpret_cast<const char*>(gguf_path_c)) : std::string();
    if (gguf_path.empty()) {
        impl_->err = "Model path is empty";
        return false;
    }

    llama_model_params mparams = llama_model_default_params();
    ggml_backend_dev_t chosen = pick_device_for_mode(cfg.compute_mode);
    ggml_backend_dev_t dev_list[2] = { chosen, nullptr };
    if (chosen != nullptr) {
        mparams.devices = dev_list;
        mparams.n_gpu_layers = cfg.n_gpu_layers != 0 ? cfg.n_gpu_layers : -1;
    } else {
        mparams.n_gpu_layers = 0;
    }

    llama_model* mdl = llama_model_load_from_file(gguf_path.c_str(), mparams);
    if (mdl == nullptr) {
        impl_->err = "Failed to load GGUF model: " + gguf_path;
        return false;
    }

    uint32_t ctx_size = cfg.n_ctx >= 512 ? cfg.n_ctx : 2048;
    int32_t threads = cfg.n_threads >= 1 ? cfg.n_threads : 4;

    llama_context_params cparams = llama_context_default_params();
    cparams.n_ctx = ctx_size;
    cparams.n_batch = std::min<uint32_t>(512, ctx_size);
    cparams.n_threads = threads;
    cparams.n_threads_batch = threads;

    llama_context* context = llama_init_from_model(mdl, cparams);
    if (context == nullptr) {
        llama_model_free(mdl);
        impl_->err = "Failed to initialize llama context";
        return false;
    }

    impl_->model = mdl;
    impl_->ctx = context;
    impl_->loaded_path = gguf_path;
    impl_->active_dev = device_label(chosen);
    impl_->n_ctx = ctx_size;
    return true;
}

void Engine::unload() {
    if (impl_ == nullptr) return;
    std::lock_guard<std::mutex> lock(impl_->mu);
    impl_->reset_unlocked();
}

bool Engine::is_loaded() const {
    if (impl_ == nullptr) return false;
    std::lock_guard<std::mutex> lock(impl_->mu);
    return impl_->model != nullptr && impl_->ctx != nullptr;
}

const uint8_t* Engine::model_path() const {
    if (impl_ == nullptr) return reinterpret_cast<const uint8_t*>("");
    std::lock_guard<std::mutex> lock(impl_->mu);
    return reinterpret_cast<const uint8_t*>(impl_->loaded_path.c_str());
}

const uint8_t* Engine::active_device() const {
    if (impl_ == nullptr) return reinterpret_cast<const uint8_t*>("CPU");
    std::lock_guard<std::mutex> lock(impl_->mu);
    return reinterpret_cast<const uint8_t*>(impl_->active_dev.c_str());
}

const uint8_t* Engine::describe_mode_device(int32_t compute_mode) const {
    if (impl_ == nullptr) return reinterpret_cast<const uint8_t*>("CPU");
    std::lock_guard<std::mutex> lock(impl_->mu);
    ggml_backend_dev_t dev = pick_device_for_mode(compute_mode);
    impl_->mode_desc_buf = device_label(dev);
    return reinterpret_cast<const uint8_t*>(impl_->mode_desc_buf.c_str());
}

const uint8_t* Engine::last_error() const {
    if (impl_ == nullptr) return reinterpret_cast<const uint8_t*>("");
    std::lock_guard<std::mutex> lock(impl_->mu);
    return reinterpret_cast<const uint8_t*>(impl_->err.c_str());
}

const uint8_t* Engine::score_json(
    const uint8_t* system_prompt_c,
    const uint8_t* user_prompt_c,
    int32_t max_tokens
) {
    std::lock_guard<std::mutex> lock(impl_->mu);
    impl_->err.clear();
    impl_->last_output.clear();

    if (impl_->model == nullptr || impl_->ctx == nullptr) {
        impl_->err = "No GGUF model loaded";
        return reinterpret_cast<const uint8_t*>("");
    }

    if (max_tokens <= 0) max_tokens = 128;

    std::string system_prompt = system_prompt_c != nullptr ? std::string(reinterpret_cast<const char*>(system_prompt_c)) : std::string();
    std::string user_prompt = user_prompt_c != nullptr ? std::string(reinterpret_cast<const char*>(user_prompt_c)) : std::string();

    const llama_vocab* vocab = llama_model_get_vocab(impl_->model);
    std::string prompt = format_chat_prompt(impl_->model, system_prompt, user_prompt);

    int32_t n_prompt = -llama_tokenize(
        vocab,
        prompt.c_str(),
        static_cast<int32_t>(prompt.size()),
        nullptr,
        0,
        true,
        true
    );
    if (n_prompt <= 0) {
        impl_->err = "Tokenization failed";
        return reinterpret_cast<const uint8_t*>("");
    }

    std::vector<llama_token> tokens(static_cast<size_t>(n_prompt));
    if (llama_tokenize(
            vocab,
            prompt.c_str(),
            static_cast<int32_t>(prompt.size()),
            tokens.data(),
            static_cast<int32_t>(tokens.size()),
            true,
            true
        ) < 0) {
        impl_->err = "Tokenization failed";
        return reinterpret_cast<const uint8_t*>("");
    }

    // Truncate prompt if it exceeds context budget leaving room for output tokens.
    const size_t max_prompt = impl_->n_ctx > static_cast<uint32_t>(max_tokens + 32)
        ? static_cast<size_t>(impl_->n_ctx - static_cast<uint32_t>(max_tokens) - 32)
        : 256;
    if (tokens.size() > max_prompt) {
        tokens.resize(max_prompt);
    }

    // Clear KV cache so every email is scored independently.
    llama_memory_clear(llama_get_memory(impl_->ctx), true);

    // Evaluate prompt in chunks of n_batch.
    const size_t batch_cap = std::min<size_t>(512, impl_->n_ctx);
    for (size_t offset = 0; offset < tokens.size(); offset += batch_cap) {
        int32_t chunk = static_cast<int32_t>(std::min(batch_cap, tokens.size() - offset));
        llama_batch batch = llama_batch_get_one(tokens.data() + offset, chunk);
        if (llama_decode(impl_->ctx, batch) != 0) {
            impl_->err = "llama_decode failed during prompt eval";
            return reinterpret_cast<const uint8_t*>("");
        }
    }

    // Build GBNF grammar-constrained greedy sampler for deterministic valid JSON.
    llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
    llama_sampler* smpl = llama_sampler_chain_init(sparams);
    llama_sampler* gram = llama_sampler_init_grammar(vocab, TRIAGE_GBNF, "root");
    if (gram != nullptr) {
        llama_sampler_chain_add(smpl, gram);
    }
    llama_sampler_chain_add(smpl, llama_sampler_init_greedy());

    std::string output;
    output.reserve(256);

    for (int32_t i = 0; i < max_tokens; ++i) {
        llama_token tok = llama_sampler_sample(smpl, impl_->ctx, -1);
        if (llama_vocab_is_eog(vocab, tok)) {
            break;
        }

        char piece[256];
        int32_t n = llama_token_to_piece(vocab, tok, piece, sizeof(piece), 0, true);
        if (n > 0) {
            output.append(piece, static_cast<size_t>(n));
            if (output.find('}') != std::string::npos) {
                break;
            }
        }

        llama_batch next_batch = llama_batch_get_one(&tok, 1);
        if (llama_decode(impl_->ctx, next_batch) != 0) {
            impl_->err = "llama_decode failed during generation";
            llama_sampler_free(smpl);
            return reinterpret_cast<const uint8_t*>("");
        }
    }

    llama_sampler_free(smpl);
    if (output.empty()) {
        impl_->err = "Model produced empty output";
        return reinterpret_cast<const uint8_t*>("");
    }
    impl_->last_output = std::move(output);
    return reinterpret_cast<const uint8_t*>(impl_->last_output.c_str());
}

} // namespace vexmail::ai
