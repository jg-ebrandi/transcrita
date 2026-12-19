# Transcrita

Aplicativo desktop local para **transcrever reuniões e vídeos**, **identificar falantes**, **gerar resumos detalhados, tarefas, backlog e perguntas-chave com IA**, e conversar com seus projetos e documentos em um **NotebookLM integrado**.

> **Privacidade e instalação limpa:** os pacotes abaixo vêm **100% vazios**, sem nenhum dado pessoal, reunião ou chave de IA pré-configurada. Cada usuário conecta sua própria chave nas Configurações.

---

## Downloads — Clique para Baixar Direto

Para cada sistema, você pode escolher entre **Instalar no computador** ou rodar direto como **Executável portátil**:

| Sistema | Instalar no PC | Executável Portátil (sem instalar) | Como usar |
| :--- | :--- | :--- | :--- |
| **macOS** | [💿 Baixar Instalador (.dmg)](https://github.com/jg-ebrandi/transcrita/raw/release/v1.0.0/Mac/Transcrita-Mac.dmg) | [⬇️ Baixar App (.zip)](https://github.com/jg-ebrandi/transcrita/raw/release/v1.0.0/Mac/Transcrita-Mac.zip) | **Instalador:** abra o `.dmg` e arraste para **Applications**.<br>**Portátil:** descompacte e abra **`Transcrita.app`**. |
| **Windows** (64-bit) | [⬇️ Baixar Pacote (.tar.xz)](https://github.com/jg-ebrandi/transcrita/raw/release/v1.0.0/Windows/Transcrita-Windows.tar.xz) | [⬇️ Baixar Executável (.tar.xz)](https://github.com/jg-ebrandi/transcrita/raw/release/v1.0.0/Windows/Transcrita-Windows.tar.xz) | Extraia o arquivo (clique direito → **Extrair** ou `tar -xf Transcrita-Windows.tar.xz`).<br>**Instalar:** abra **`Instalar_Transcrita.bat`**.<br>**Portátil:** abra direto **`Transcrita.exe`**. |
| **Linux** (64-bit) | [⬇️ Baixar Pacote (.tar.xz)](https://github.com/jg-ebrandi/transcrita/raw/release/v1.0.0/Linux/Transcrita-Linux.tar.xz) | [⬇️ Baixar Executável (.tar.xz)](https://github.com/jg-ebrandi/transcrita/raw/release/v1.0.0/Linux/Transcrita-Linux.tar.xz) | Extraia com `tar -xf Transcrita-Linux.tar.xz`.<br>**Instalar:** execute **`./instalar-transcrita.sh`**.<br>**Portátil:** execute direto **`./transcrita-desktop`**. |

> **Importante (macOS):** como o app não passa pela loja paga da Apple (*Notarization*), ao baixar da internet o macOS mostra o aviso *"A Apple não pôde verificar se o item Transcrita está livre de algum malware"*. Para liberar na primeira vez:
> 1. Clique em **OK** no aviso.
> 2. Abra **Ajustes do Sistema → Privacidade e Segurança**, role até o final e clique em **"Abrir Mesmo Assim"** ao lado de *Transcrita*.
> *(Ou rode no Terminal: `xattr -cr ~/Downloads/Transcrita.app`)*

---

## Funcionalidades Principais *(macOS, Windows e Linux)*

### 1. Gravação e Transcrição ao Vivo
- Captura simultaneamente o **microfone (`Você`)** e o **áudio do computador (`Sistema`)** (Teams, Meet, Zoom, vídeos), com filtro de ruído de fundo configurável e medidores de voz em tempo real.
- No **macOS**, a transcrição ao vivo roda localmente com o motor nativo da Apple; no **Windows e Linux**, utiliza sua conta Gemini ou OpenAI conectada em *Configurações → Contas de IA*.
- **Perguntas-Chave ao vivo:** inicia sempre **pausada** e permite gerar perguntas estratégicas a qualquer momento ou automaticamente no intervalo configurado (ex.: a cada 10 min).
- **Revisão inteligente de texto:** corrige acentuação, pontuação, vírgulas e termos das suas *Palavras personalizadas* usando o contexto da reunião.

### 2. Identificação de Falantes e Nomes
- Separa falas de `Você` e dos demais participantes durante a reunião ou na importação de transcrições do Teams/Zoom.
- **Identificação automática por contexto (`Identificar com IA`):** a IA analisa os diálogos (ex.: quando alguém chama outra pessoa pelo nome e ela responde) para preencher os nomes reais automaticamente.
- Pelo botão **Falantes**, renomeie ou unifique qualquer participante em segundos (no macOS também permite salvar perfis vocais locais).

### 3. Importação de Vídeos e Transcrições
- Importe gravações em vídeo/áudio (`.mp4`, `.mov`, `.m4a`, `.mp3`, `.wav`) ou arquivos de transcrição (`.docx`, `.doc`, `.pdf`, `.txt`, `.srt`, `.vtt`).
- **Separação automática por falante e horário** em transcrições importadas do Microsoft Teams/Zoom.
- Quando você envia vídeo e transcrição juntos, o app evita trabalho duplicado usando o texto anexado para gerar o resumo rapidamente.

### 4. Resumos Detalhistas, Tarefas e Backlog
- **Resumo Executivo** completo em português.
- **Decisões tomadas** e **Observações / Riscos**.
- **Lista de Tarefas** com responsável, prioridade e checkbox de conclusão.
- **Backlog** detalhado com categoria (*Feature*, *Melhoria*, *Dívida Técnica*, *Ideia*, *Pesquisa*).
- **Perguntas-Chave** geradas automaticamente após o resumo ou sob demanda na aba *Perguntas*.

### 5. Organização por Pastas (Guarda-Chuva)
- Organize todo o seu trabalho na hierarquia:
  **`Consultoria › Cliente › Área / Demanda › Projeto`**
- Controle de **Status do Projeto** (*Em desenvolvimento*, *Bloqueado*, *Entregue*, *Cancelado*), **Tags** e **Anotações**.
- **Resumo Total Consolidado** por Projeto, Área, Cliente ou Consultoria considerando todas as reuniões e documentos daquela pasta.
- Seleção múltipla para mover ou excluir várias reuniões de uma vez.

### 6. Ask AI · NotebookLM por Pasta
- Chat inteligente isolado por contexto: o chat de um **Projeto** responde apenas com base naquele projeto; o chat de uma **Área/Cliente/Consultoria** enxerga todos os projetos e reuniões gerais daquele agrupamento.
- **Base de Conhecimento:** anexe documentos (`.pdf`, `.docx`, `.xlsx`, `.pptx`, `.txt`, etc.) ou vincule uma **pasta de projeto/código**.
- Respostas visuais com **emojis, tópicos, cartões coloridos de destaque, tabelas completas e gráficos**, além de exportação direta para **PDF, Word, Excel e Markdown**.
- Consulta à internet **desativada por padrão** (você ativa só quando quiser complementar).

### 7. Múltiplas IAs, Modo Econômico e Segurança
- Conecte simultaneamente **Gemini**, **Claude**, **OpenAI**, **DeepSeek** e **IA Local (Ollama)**.
- **Escolha automática:** seleciona a melhor IA e nível de inteligência conforme a tarefa (ou permite escolher manualmente no chat).
- **Modo Econômico:** prioriza os modelos mais econômicos e reduz o consumo de créditos.
- **Limite de segurança por minuto:** protege contra chamadas repetidas ou em loop.

### 8. Armazenamento Local, Portátil e Compartilhamento
- Todos os dados ficam salvos **localmente no seu computador**, já organizados nas pastas **`Consultoria / Cliente / Área / Projeto`**.
- **Escolha onde salvar os dados:** em *Configurações › Preferências*, selecione qualquer pasta do computador, pendrive, HD externo, Google Drive ou iCloud.
- **Exportar em ZIP (`.zip`) e Importar (`.transcrita` / `.zip`):** exporte uma Consultoria, Cliente, Área ou Projeto inteiro em um arquivo `.zip` (com resumos, transcrições, documentos e vídeos) para enviar para colegas importarem direto no app.
- **Modo Claro / Escuro** adaptativo e opção de **Iniciar automaticamente ao ligar o computador**.
