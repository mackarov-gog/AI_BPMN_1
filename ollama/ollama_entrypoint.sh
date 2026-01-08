#!/bin/bash
# Содержимое файла: entrypoint_ollama.sh
set -e # Выход при любой ошибке

# --- Переменные окружения (должны быть переданы из docker-compose.yml) ---
GGUF_FILENAME="${GGUF_FILE}"
OLLAMA_MODEL_NAME="${OLLAMA_MODEL_NAME:-custom_model}" # Имя модели в Ollama по умолчанию
MODEL_DIR="${MODEL_FOLDER}" # Директория, куда скачивается GGUF
GGUF_FILE_PATH="${HF_MODEL_FILE_PATH}" # Полный путь к GGUF
TEMP_MODELFILE="Modelfile" # Уникальный временный файл
WAIT_TIMEOUT=600 # Увеличим время ожидания файла до 10 минут
SERVER_WAIT_TIMEOUT=120 # Время ожидания готовности временного сервера

echo "--- Ollama Entrypoint Script ---"
echo "Ожидаемый GGUF файл: ${GGUF_FILE_PATH}"
echo "Имя модели Ollama: ${OLLAMA_MODEL_NAME}"

# Проверка наличия переменных
if [ -z "$GGUF_FILENAME" ]; then
  echo "Ошибка: Переменная окружения GGUF_FILE не установлена!" >&2
  exit 1
fi
if [ -z "$OLLAMA_MODEL_NAME" ]; then
    echo "Ошибка: Переменная окружения OLLAMA_MODEL_NAME не установлена!" >&2
    exit 1
fi

# Ожидание появления файла GGUF
echo "Ожидание скачивания файла ${GGUF_FILENAME}..."
counter=0
while [ ! -f "${GGUF_FILE_PATH}" ]; do
  if [ $counter -ge $WAIT_TIMEOUT ]; then
    echo "Ошибка: Файл ${GGUF_FILE_PATH} не появился в течение ${WAIT_TIMEOUT} секунд." >&2
    exit 1
  fi
  echo "Файл пока не найден, ожидание 5 сек... ($counter/$WAIT_TIMEOUT)"
  sleep 5
  counter=$((counter + 5))
done
echo "Файл ${GGUF_FILE_PATH} найден."

# Функция для создания модели, если она еще не существует
create_model_if_needed() {
  echo "Проверка существования модели '${OLLAMA_MODEL_NAME}' в Ollama..."

  # Запускаем временный сервер Ollama для проверки и создания
  echo "Запуск временного сервера Ollama для операций..."
  ollama serve &
  SERVER_PID=$!
  # Ловушка для гарантированного убийства сервера при выходе из функции или скрипта
  trap 'echo "Остановка временного сервера Ollama (PID: $SERVER_PID)..."; kill $SERVER_PID; wait $SERVER_PID 2>/dev/null; echo "Временный сервер остановлен."; exit 1' INT TERM EXIT

  # Ожидание готовности сервера
  echo "Ожидание готовности сервера Ollama (до ${SERVER_WAIT_TIMEOUT} сек)..."
  max_wait=$SERVER_WAIT_TIMEOUT
  current_wait=0
  while ! curl -sf http://localhost:11434/ > /dev/null; do
      if [ $current_wait -ge $max_wait ]; then
          echo "Ошибка: Временный сервер Ollama не ответил в течение $max_wait сек." >&2
          # trap сработает при exit 1
          exit 1
      fi
      echo "Сервер Ollama недоступен, ожидание 2 сек... ($current_wait/$max_wait)"
      sleep 2
      current_wait=$((current_wait + 2))
  done
  echo "Временный сервер Ollama готов."

  # Проверяем, существует ли уже модель
  if ollama list | awk '{print $1}' | grep -q "^${OLLAMA_MODEL_NAME}:latest$"; then
    echo "Модель '${OLLAMA_MODEL_NAME}' уже существует в Ollama. Пропускаем создание."
  else
    echo "Модель '${OLLAMA_MODEL_NAME}' не найдена. Создание из ${GGUF_FILE_PATH}..."
    # Создаем временный Modelfile

    # Создаем модель
    echo "Выполнение: ollama create ${OLLAMA_MODEL_NAME} -f ${TEMP_MODELFILE}"
    if ollama create "${OLLAMA_MODEL_NAME}" -f "${TEMP_MODELFILE}"; then
      echo "Модель '${OLLAMA_MODEL_NAME}' успешно создана."
    else
      echo "Ошибка при создании модели '${OLLAMA_MODEL_NAME}'." >&2
      # trap сработает при exit 1
      exit 1
    fi
  fi

  # Убираем ловушку trap перед штатной остановкой сервера
  trap - INT TERM EXIT
  echo "Остановка временного сервера Ollama (PID: $SERVER_PID)..."
  kill $SERVER_PID
  wait $SERVER_PID 2>/dev/null # Дожидаемся завершения
  echo "Временный сервер остановлен."
}

# Выполняем функцию создания модели
create_model_if_needed

echo "--- Запуск основного сервера Ollama ---"
# Заменяем текущий процесс скрипта на основной сервер Ollama
# Все последующие сигналы (например, SIGTERM от docker stop) будут переданы ollama serve
exec ollama serve