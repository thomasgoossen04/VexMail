#pragma once

#include <cstdint>

namespace vexmail::ai {

// Compute target mode for embedded llama.cpp inference:
//   0 = CPU only (default, maximum compatibility)
//   1 = Efficiency (prefer integrated GPU, fallback to GPU -> CPU)
//   2 = Performance (prefer dedicated GPU, fallback to iGPU -> CPU)
struct EngineConfig {
    uint32_t n_ctx;
    int32_t n_threads;
    int32_t n_gpu_layers;
    int32_t compute_mode;
};

class Engine {
public:
    Engine();
    ~Engine();

    Engine(const Engine&) = delete;
    Engine& operator=(const Engine&) = delete;

    bool load_model(const uint8_t* gguf_path, EngineConfig cfg);
    void unload();
    bool is_loaded() const;
    const uint8_t* model_path() const;
    const uint8_t* active_device() const;
    const uint8_t* describe_mode_device(int32_t compute_mode) const;
    const uint8_t* last_error() const;

    // Runs GBNF grammar-constrained JSON inference for email triage.
    // Returns a null-terminated JSON string owned by Engine (valid until next call),
    // or "" on error (check last_error()).
    const uint8_t* score_json(
        const uint8_t* system_prompt,
        const uint8_t* user_prompt,
        int32_t max_tokens = 128
    );

private:
    struct Impl;
    Impl* impl_;
};

} // namespace vexmail::ai
