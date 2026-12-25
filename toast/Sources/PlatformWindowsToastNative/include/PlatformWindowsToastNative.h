#pragma once
#include <stdint.h>

typedef struct {
    int32_t arguments;
    int32_t typed;
} platform_windows_toast_answer;

int32_t platform_windows_toast_answers_start(const uint16_t *class_id, int32_t class_id_length, const uint16_t *input, int32_t input_length, void (*wake)(void));
int32_t platform_windows_toast_answers_take(platform_windows_toast_answer *answer, uint16_t *arguments, int32_t arguments_capacity, uint16_t *typed, int32_t typed_capacity);
void platform_windows_toast_answers_stop(void);
