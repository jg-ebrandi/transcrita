# Transcrita

Aplicativo nativo para macOS (SwiftUI) para gravar e transcrever reuniões localmente (microfone + áudio do sistema), formular **perguntas-chave ao vivo** durante a reunião e gerar **resumo executivo, decisões, observações, tarefas e backlog** ao finalizar.

## Recursos

- **Captura de Áudio Nativa (sem drivers extras)**:
  - **Microfone (`[Você]`)** via `AVAudioEngine`
  - **Áudio do Sistema (`[Sistema]`)** via `ScreenCaptureKit`
- **Transcrição Local**:
  - **Apple Speech (On-Device)** pronto para uso imediato em `pt-BR`
  - **Whisper Local (`whisper.cpp`)** configurável via `./scripts/setup-whisper.sh`
- **Perguntas-Chave ao Vivo**:
  - Analisa a transcrição em andamento em intervalos configuráveis (ou sob demanda no botão **Gerar Agora**) para sugerir perguntas estratégicas.
- **Resumo Pós-Reunião**:
  - Gera **Resumo Executivo**, **Decisões**, **Observações**, **Tarefas** (com responsável, prioridade e checkboxes interativos) e **Backlog**.
  - Exportação e cópia em **Markdown (`.md`)**.
- **Provedores de IA Suportados**:
  - **Gemini** (padrão: `gemini-3.5-flash-lite`)
  - **OpenAI** (`gpt-4o-mini` / `gpt-4o`)
  - **Ollama (Local)** (`http://localhost:11434`)

## Como Compilar e Abrir

```bash
chmod +x scripts/build-app.sh scripts/setup-whisper.sh
./scripts/build-app.sh
open Transcrita.app
```

Na primeira execução, o macOS solicitará permissões de **Microfone**, **Gravação de Tela e Áudio do Sistema** e **Reconhecimento de Fala**.

## Opcional: Instalar Whisper Local (`whisper.cpp`)

```bash
./scripts/setup-whisper.sh small
```

Depois, em **Configurações > Transcrição Local**, selecione **Whisper Local (whisper.cpp)**.
