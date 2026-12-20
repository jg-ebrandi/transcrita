import Foundation

enum AIServiceError: LocalizedError {
    case missingApiKey(AIProvider)
    case invalidURL
    case httpError(Int, String)
    case invalidResponse(String)
    case guardBlocked(String)

    var errorDescription: String? {
        switch self {
        case .missingApiKey(let provider):
            return "Configure a chave de API do \(provider.rawValue) nas Configurações para usar os recursos de IA."
        case .invalidURL:
            return "URL do provedor de IA inválida."
        case .httpError(let code, let body):
            if code == 429 {
                return "Limite de requisições ou tokens por minuto atingido no provedor de IA (HTTP 429). Aguarde cerca de 30 segundos e tente novamente, ou troque o provedor/modelo nas Configurações."
            }
            if [500, 502, 503, 504, 529].contains(code) {
                return "O provedor de IA está sobrecarregado ou indisponível no momento (HTTP \(code)). Seus dados estão salvos. Aguarde um pouco e tente novamente, ou troque o provedor/modelo em Configurações."
            }
            return "Erro HTTP \(code) da IA: \(body)"
        case .invalidResponse(let detail):
            return "Não foi possível interpretar a resposta da IA: \(detail)"
        case .guardBlocked(let reason):
            return reason
        }
    }
}

/// Anti-loop & credit-protection guard: rate limits, deduplicates identical prompts, and tracks session usage.
@MainActor
final class AIGuard: ObservableObject {
    static let shared = AIGuard()

    @Published private(set) var sessionCalls: Int = 0
    @Published private(set) var sessionEstimatedTokens: Int = 0

    private var callTimestamps: [Date] = []
    private var recentFingerprints: [Int: (date: Date, response: String)] = [:]
    private var inFlightFingerprints: Set<Int> = []

    func resetStats() {
        sessionCalls = 0
        sessionEstimatedTokens = 0
    }

    func checkAndAcquire(fingerprint: Int, maxPerMinute: Int) throws -> String? {
        let now = Date()
        callTimestamps.removeAll { now.timeIntervalSince($0) > 60 }

        if callTimestamps.count >= maxPerMinute {
            throw AIServiceError.guardBlocked(
                "Proteção anti-loop ativada: limite de \(maxPerMinute) chamadas por minuto atingido. Aguarde alguns segundos antes de tentar novamente."
            )
        }

        if inFlightFingerprints.contains(fingerprint) {
            throw AIServiceError.guardBlocked(
                "Uma requisição idêntica já está em andamento (proteção contra chamadas duplicadas)."
            )
        }

        // Return cached result if identical prompt was answered in the last 30 seconds
        if let cached = recentFingerprints[fingerprint], now.timeIntervalSince(cached.date) < 30 {
            DebugLog.write("AIGuard: resposta reutilizada do cache anti-loop")
            return cached.response
        }

        inFlightFingerprints.insert(fingerprint)
        callTimestamps.append(now)
        sessionCalls += 1
        return nil
    }

    func release(fingerprint: Int, promptChars: Int, response: String?) {
        inFlightFingerprints.remove(fingerprint)
        if let response {
            let totalChars = promptChars + response.count
            sessionEstimatedTokens += max(1, totalChars / 4)
            recentFingerprints[fingerprint] = (Date(), response)
            if recentFingerprints.count > 25 {
                let cutoff = Date().addingTimeInterval(-30)
                recentFingerprints = recentFingerprints.filter { $0.value.date > cutoff }
            }
        }
    }
}

private struct QuestionsPayload: Decodable {
    struct Item: Decodable {
        let question: String
        let rationale: String?
    }
    let questions: [Item]
}

private struct SummaryPayload: Decodable {
    struct TaskItem: Decodable {
        let title: String
        let owner: String?
        let priority: String?
        let dueDate: String?
    }
    struct BacklogEntry: Decodable {
        let title: String
        let description: String?
        let category: String?
    }
    let title: String?
    let executiveSummary: String?
    let observations: [String]?
    let decisions: [String]?
    let tasks: [TaskItem]?
    let backlog: [BacklogEntry]?
}

private struct ProjectSummaryPayload: Decodable {
    struct TaskItem: Decodable {
        let title: String
        let owner: String?
        let priority: String?
        let dueDate: String?
    }
    struct BacklogEntry: Decodable {
        let title: String
        let description: String?
        let category: String?
    }
    let executiveSummary: String?
    let currentSituation: String?
    let progress: [String]?
    let decisions: [String]?
    let risks: [String]?
    let openTasks: [TaskItem]?
    let backlog: [BacklogEntry]?
    let nextSteps: [String]?
    let timeline: [String]?
}

final class AIService: @unchecked Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 180
        config.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: config)
    }

    @MainActor
    func generateKeyQuestions(
        transcript: String,
        existingQuestions: [KeyQuestion],
        personaContext: String = "",
        settings: AppSettings
    ) async throws -> [KeyQuestion] {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // Keep recent context (~8000 chars) for fast live responses
        let context = String(trimmed.suffix(8000))
        let existingList = existingQuestions
            .filter { !$0.isDismissed }
            .map { "- \($0.text)" }
            .joined(separator: "\n")

        let personaBlock = personaContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : """

            PERFIL DO USUÁRIO, INTUITO NO PROJETO E CONTEXTO DOS ARQUIVOS:
            \(personaContext)

            REGRA DE ADAPTAÇÃO:
            - Adapte o olhar e o foco das perguntas à profissão ou área de estudo do usuário e ao seu intuito neste projeto (ex.: se for Engenheiro de Dados, foque em arquitetura, fontes, pipelines e regras; se for Psicólogo, foque em escuta clínica, hipóteses e acolhimento; se for Estudante, foque em dúvidas de compreensão e pontos-chave da matéria).
            - PORÉM, a regra principal continua sendo o contexto real da conversa atual e os documentos/histórico do projeto — nunca invente ou force assuntos desconectados da conversa.
            """

        let systemPrompt = """
        Você é um copiloto estratégico de reuniões em tempo real.
        A reunião pode ter de 2 a 10+ participantes, com interrupções, perguntas e trocas rápidas de turno.
        [Você] é o microfone do usuário e [Sistema] reúne os demais participantes remotos.\(personaBlock)
        Analise a transcrição parcial da reunião e formule de 3 a 4 perguntas-chave curtas, diretas e de alto impacto que o usuário pode fazer AGORA na reunião para:
        - responder ou aprofundar perguntas/interrupções que ficaram em aberto,
        - esclarecer ambiguidades de escopo, contexto ou entendimento,
        - identificar responsáveis, prazos, próximos passos ou dependências não definidos,
        - levantar riscos, hipóteses relevantes ou pontos de atenção importantes para o perfil do usuário.

        Responda EXCLUSIVAMENTE em JSON válido no formato:
        {
          "questions": [
            {
              "question": "Pergunta clara em português",
              "rationale": "Motivo curto (máx 12 palavras)"
            }
          ]
        }
        Não repita perguntas já listadas.
        """

        let userPrompt = """
        Perguntas já sugeridas anteriormente (não repetir):
        \(existingList.isEmpty ? "Nenhuma" : existingList)

        Transcrição até o momento:
        \(context)
        """

        let raw = try await complete(systemPrompt: systemPrompt, userPrompt: userPrompt, complexity: .light, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.invalidResponse("JSON vazio")
        }

        do {
            let decoded = try JSONDecoder().decode(QuestionsPayload.self, from: data)
            return decoded.questions.map {
                KeyQuestion(text: $0.question, rationale: $0.rationale ?? "")
            }
        } catch {
            throw AIServiceError.invalidResponse(error.localizedDescription)
        }
    }

    @MainActor
    func generateMeetingSummary(
        transcript: String,
        questions: [KeyQuestion],
        personaContext: String = "",
        settings: AppSettings
    ) async throws -> MeetingSummary {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return MeetingSummary(
                title: "Reunião sem transcrição",
                executiveSummary: "Não houve fala transcrita nesta reunião."
            )
        }

        let questionsText = questions
            .filter { !$0.isDismissed }
            .map { "- \($0.text)" }
            .joined(separator: "\n")

        let personaBlock = personaContext.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : """

            PERFIL DO USUÁRIO, INTUITO NO PROJETO E CONTEXTO DO PROJETO:
            \(personaContext)
            Leve em consideração a profissão ou área de estudo do usuário e o intuito dele no projeto ao redigir o resumo, observações, tarefas e backlog — sempre mantendo como regra absoluta o contexto real da conversa e os documentos do projeto.
            """

        let detailInstruction = settings.economicMode
            ? "Seja conciso e objetivo (Modo Econômico)."
            : """
            NÍVEL DE DETALHE EXIGIDO (SEJA DETALHISTA E EXAUSTIVO):
            - NÃO generalize nem resuma várias ações em uma só frase genérica.
            - Extraia TODAS as ações combinadas, alinhamentos, exportações, compartilhamentos, validações, mapeamentos técnicos e acompanhamentos mencionados — mesmo os pequenos ou citados no fim da reunião.
            - Preserve nomes exatos de pessoas, equipes, ferramentas, sistemas, tabelas, regras de negócio, métricas e siglas citados na conversa.
            - No backlog, detalhe cada melhoria, regra de negócio, exceção ou integração futura com contexto técnico completo na descrição.
            """

        let systemPrompt = """
        Você é um assistente especialista em atas de reunião, síntese profissional e acadêmica.
        Analise a transcrição completa da reunião (onde [Você] é o microfone do usuário, [Participante N] ou nomes próprios são outros participantes — de 2 a 10+ pessoas, incluindo interrupções, perguntas e debates) e gere uma ata detalhada e completa em Português (pt-BR).\(personaBlock)
        Dê atenção especial a perguntas feitas durante a reunião, interrupções/divergências, regras técnicas e compromissos assumidos.
        O texto pode conter várias fontes (vídeo, transcrição importada, reunião), separadas por linhas "=== FONTE: ... ===". Nesse caso, consolide tudo em uma única síntese e cite a fonte quando relevante.

        \(detailInstruction)

        Responda EXCLUSIVAMENTE em JSON válido com esta estrutura exata:
        {
          "title": "Título claro e descritivo da reunião",
          "executiveSummary": "Resumo executivo completo em 2 a 4 parágrafos, cobrindo objetivo, principais temas técnicos/negócio, pontos críticos e encaminhamentos",
          "decisions": ["Decisão concreta tomada (com contexto e sistemas/regras envolvidos)"],
          "observations": ["Observação importante, risco, exceção de regra ou ponto de atenção detalhado"],
          "tasks": [
            {
              "title": "[Área/Tema] Descrição detalhada e acionável da tarefa (incluindo sistemas, planilhas, pessoas ou regras envolvidas)",
              "owner": "Nome completo ou [Você] / A definir",
              "priority": "Alta | Média | Baixa",
              "dueDate": "Prazo mencionado ou vazio"
            }
          ],
          "backlog": [
            {
              "title": "Item futuro, regra a mapear, integração ou melhoria técnica específica",
              "description": "Descrição detalhada explicando o que precisa ser feito, regras/exceções citadas, sistemas envolvidos e impacto",
              "category": "Feature | Melhoria | Dívida Técnica | Ideia | Pesquisa"
            }
          ]
        }
        """

        let userPrompt = """
        Perguntas-chave levantadas durante a reunião:
        \(questionsText.isEmpty ? "Nenhuma" : questionsText)

        Transcrição completa:
        \(trimmed)
        """

        let complexity: TaskComplexity = trimmed.count >= 12_000 ? .high : .medium
        let raw = try await complete(systemPrompt: systemPrompt, userPrompt: userPrompt, complexity: complexity, settings: settings)
        let jsonString = extractJSON(from: raw)
        guard let data = jsonString.data(using: .utf8) else {
            throw AIServiceError.invalidResponse("JSON vazio")
        }

        do {
            let decoded = try JSONDecoder().decode(SummaryPayload.self, from: data)
            let tasks = (decoded.tasks ?? []).map {
                ActionTask(
                    title: $0.title,
                    owner: $0.owner ?? "A definir",
                    priority: $0.priority ?? "Média",
                    dueDate: $0.dueDate ?? ""
                )
            }
            let backlog = (decoded.backlog ?? []).map {
                BacklogItem(
                    title: $0.title,
                    description: $0.description ?? "",
                    category: $0.category ?? "Ideia"
                )
            }
            return MeetingSummary(
                title: decoded.title ?? "Resumo da Reunião",
                executiveSummary: decoded.executiveSummary ?? "",
                observations: decoded.observations ?? [],
                decisions: decoded.decisions ?? [],
                tasks: tasks,
                backlog: backlog,
                generatedAt: Date()
            )
        } catch {
            throw AIServiceError.invalidResponse(error.localizedDescription)
        }
    }

    /// Corrige acentuação, pontuação, concordância e termos técnicos usando o contexto da conversa.
    /// Retorna textos na mesma ordem/quantidade; em caso de falha em um lote, mantém o original.
    @MainActor
    func refineTranscriptTexts(
        _ texts: [String],
        glossary: String,
        settings: AppSettings,
        onProgress: ((Double) -> Void)? = nil
    ) async -> [String] {
        guard !texts.isEmpty else { return texts }
        var result = texts

        // Lotes de ~5000 caracteres com numeração para preservar a ordem
        var batches: [[Int]] = []
        var current: [Int] = []
        var size = 0
        for (i, t) in texts.enumerated() {
            if size + t.count > 5000, !current.isEmpty {
                batches.append(current)
                current = []
                size = 0
            }
            current.append(i)
            size += t.count
        }
        if !current.isEmpty { batches.append(current) }

        let systemPrompt = """
        Você revisa transcrições automáticas de reuniões em português do Brasil (ou no idioma original do trecho).
        Para cada linha numerada, corrija SOMENTE: acentuação, ortografia, pontuação (vírgulas, pontos, interrogações), letras maiúsculas, concordância e palavras mal reconhecidas que o CONTEXTO da conversa e o GLOSSÁRIO deixem claras (nomes próprios, siglas, termos técnicos).
        NÃO resuma, NÃO remova conteúdo, NÃO invente informações, NÃO una nem divida linhas e NÃO traduza.
        Responda EXCLUSIVAMENTE em JSON válido: {"lines": ["linha 1 corrigida", "linha 2 corrigida", ...]} com exatamente o mesmo número de itens, na mesma ordem.
        """

        var previousTail = ""
        for (bIndex, batch) in batches.enumerated() {
            let numbered = batch.enumerated().map { "\($0.offset + 1). \(texts[$0.element])" }.joined(separator: "\n")
            var prompt = ""
            if !glossary.isEmpty { prompt += "GLOSSÁRIO (grafias corretas): \(glossary)\n\n" }
            if !previousTail.isEmpty { prompt += "CONTEXTO ANTERIOR (não reescrever): \(previousTail)\n\n" }
            prompt += "LINHAS PARA REVISAR:\n\(numbered)"

            do {
                let raw = try await complete(systemPrompt: systemPrompt, userPrompt: prompt, complexity: .light, settings: settings)
                if let data = extractJSON(from: raw).data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let lines = obj["lines"] as? [String],
                   lines.count == batch.count {
                    for (k, idx) in batch.enumerated() {
                        let fixed = lines[k].trimmingCharacters(in: .whitespacesAndNewlines)
                        // Proteção: ignora correções que mudam drasticamente o tamanho
                        let orig = texts[idx]
                        if !fixed.isEmpty, Double(fixed.count) > Double(orig.count) * 0.6, Double(fixed.count) < Double(orig.count) * 1.6 {
                            result[idx] = fixed
                        }
                    }
                } else {
                    DebugLog.write("Refino de transcrição: lote \(bIndex + 1) com formato inesperado; mantido original")
                }
            } catch {
                DebugLog.write("Refino de transcrição falhou no lote \(bIndex + 1): \(error.localizedDescription)")
            }
            previousTail = String(batch.suffix(3).map { result[$0] }.joined(separator: " ").suffix(400))
            onProgress?(Double(bIndex + 1) / Double(batches.count))
        }
        return result
    }

    /// Tenta identificar os nomes reais de falantes genéricos ("Participante 1", "Sistema", "Vídeo")
    /// analisando diálogos, chamamentos e respostas no contexto da transcrição.
    @MainActor
    func inferSpeakerNames(
        segments: [TranscriptSegment],
        glossary: String,
        settings: AppSettings
    ) async -> [String: String] {
        let genericLabels = Set(
            segments.map(\.speakerLabel).filter {
                $0.hasPrefix("Participante ") || $0 == "Sistema" || $0 == "Vídeo"
            }
        )
        guard !genericLabels.isEmpty else { return [:] }

        // Monta diálogo compacto mantendo rótulos e timestamps
        var lines: [String] = []
        var totalChars = 0
        for seg in segments where !seg.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let label = seg.speakerLabel.isEmpty ? seg.source.rawValue : seg.speakerLabel
            let time = seg.formattedTimestamp.isEmpty ? "" : "[\(seg.formattedTimestamp)] "
            let line = "\(time)[\(label)]: \(seg.text)"
            if totalChars + line.count > 12_000 { break }
            lines.append(line)
            totalChars += line.count + 1
        }
        guard !lines.isEmpty else { return [:] }

        let systemPrompt = """
        Você analisa transcrições de reuniões para identificar o NOME REAL dos participantes com base no contexto das falas.
        Observe especialmente:
        1. Quando alguém chama outra pessoa pelo nome (ex.: "[Você]: João, você já validou?" e o trecho seguinte "[Participante 1]: Sim, já validei") -> Participante 1 é "João".
        2. Autoapresentações (ex.: "Aqui é a Maria", "Oi pessoal, sou o Carlos").
        3. Referências diretas no diálogo que deixem claro quem está falando em determinado rótulo.

        REGRAS ESTRITAS:
        - Só mapeie os rótulos genéricos listados: \(genericLabels.sorted().joined(separator: ", ")).
        - NÃO invente nomes. Se não houver evidência clara no diálogo para um rótulo, OMITA-O da resposta.
        - Use apenas o primeiro nome ou nome próprio claro (ex.: "João", "Maria Silva").

        Responda EXCLUSIVAMENTE em JSON válido:
        {"speakers": {"Participante 1": "Nome"}}
        """

        var userPrompt = ""
        if !glossary.isEmpty {
            userPrompt += "NOMES/GLOSSÁRIO DO PROJETO: \(glossary)\n\n"
        }
        userPrompt += "TRANSCRIÇÃO:\n\(lines.joined(separator: "\n"))"

        do {
            let raw = try await complete(systemPrompt: systemPrompt, userPrompt: userPrompt, complexity: .light, settings: settings)
            guard let data = extractJSON(from: raw).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let map = obj["speakers"] as? [String: String] else {
                return [:]
            }
            var valid: [String: String] = [:]
            for (k, v) in map where genericLabels.contains(k) {
                let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty, clean != k, !clean.hasPrefix("Participante ") {
                    valid[k] = clean
                }
            }
            return valid
        } catch {
            DebugLog.write("Inferência de nomes de falantes falhou: \(error.localizedDescription)")
            return [:]
        }
    }

    @MainActor
    func generateProjectSummary(
        project: Project,
        meetings: [Meeting],
        documents: [KnowledgeDocument] = [],
        settings: AppSettings
    ) async throws -> ProjectSummary {
        let usable = meetings
            .filter { $0.summary != nil || $0.hasTranscript || !$0.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.startedAt < $1.startedAt }

        guard !usable.isEmpty || !project.notes.isEmpty || !documents.isEmpty else {
            return ProjectSummary(
                executiveSummary: "Este projeto ainda não tem reuniões, documentos nem anotações para resumir.",
                meetingCount: 0
            )
        }

        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .short
        dateFormatter.locale = Locale(identifier: "pt_BR")

        var context = ""
        if !settings.workspaceProfileSummary.isEmpty {
            context += "PERFIL DO USUÁRIO (WORKSPACE):\n\(settings.workspaceProfileSummary)\n\n"
        }
        context += "PROJETO: \(project.name)\n"
        if !project.userIntent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            context += "INTUITO / PAPEL DO USUÁRIO NESTE PROJETO: \(project.userIntent)\n"
        }
        if !project.client.isEmpty { context += "CLIENTE: \(project.client)\n" }
        if !project.consultancy.isEmpty { context += "CONSULTORIA: \(project.consultancy)\n" }
        context += "STATUS ATUAL: \(project.status.rawValue)\n"
        if !project.tags.isEmpty { context += "TAGS: \(project.tags.joined(separator: ", "))\n" }
        if !project.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            context += "\nANOTAÇÕES DO PROJETO:\n\(project.notes)\n"
        }

        context += "\nREUNIÕES E FONTES (ordem cronológica):\n"
        for (index, meeting) in usable.enumerated() {
            context += "\n### [\(index + 1)] \(meeting.title) — \(dateFormatter.string(from: meeting.startedAt))\n"
            if let s = meeting.summary {
                if !s.executiveSummary.isEmpty { context += "Resumo: \(s.executiveSummary)\n" }
                if !s.decisions.isEmpty { context += "Decisões: \(s.decisions.joined(separator: " | "))\n" }
                if !s.observations.isEmpty { context += "Observações: \(s.observations.joined(separator: " | "))\n" }
                if !s.tasks.isEmpty {
                    let tasks = s.tasks.map { "\($0.isCompleted ? "(feita) " : "")\($0.title) [resp.: \($0.owner), prioridade: \($0.priority)\($0.dueDate.isEmpty ? "" : ", prazo: \($0.dueDate)")]" }
                    context += "Tarefas: \(tasks.joined(separator: " | "))\n"
                }
                if !s.backlog.isEmpty {
                    context += "Backlog: \(s.backlog.map { "[\($0.category)] \($0.title)" }.joined(separator: " | "))\n"
                }
            }
            if meeting.hasTranscript {
                context += "Transcrição completa:\n\(meeting.fullTranscriptText)\n"
            }
            if !meeting.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                context += "Anotações da reunião: \(meeting.notes)\n"
            }
        }
        if !documents.isEmpty {
            context += "\nDOCUMENTOS E APRESENTAÇÕES DO PROJETO:\n"
            for doc in documents {
                context += "\n### [DOC] \(doc.fileName)\n\(doc.extractedText)\n"
            }
        }

        let detailRule = settings.economicMode
            ? "Seja conciso (Modo Econômico)."
            : "Seja detalhista: preserve TODAS as tarefas em aberto, alinhamentos, regras técnicas, sistemas e itens de backlog com descrições completas, sem agrupar ações distintas em um item genérico."

        let systemPrompt = """
        Você é um gerente de projetos sênior de consultoria. Com base em TODAS as reuniões, fontes e anotações de um projeto, produza um resumo consolidado, detalhado e atualizado do projeto, em Português (pt-BR).
        Considere o STATUS ATUAL informado (se estiver Bloqueado, destaque os bloqueios; se Entregue, destaque entregas e lições; se Cancelado, o motivo e o estado final).
        Una apenas informações idênticas, mantenha a evolução no tempo e não invente fatos que não estejam nas fontes.
        \(detailRule)

        Responda EXCLUSIVAMENTE em JSON válido com esta estrutura:
        {
          "executiveSummary": "Visão geral detalhada do projeto em 2 a 4 parágrafos",
          "currentSituation": "Onde o projeto está hoje, em 1 a 2 parágrafos",
          "progress": ["Avanço ou entrega realizada"],
          "decisions": ["Decisão importante tomada"],
          "risks": ["Risco, bloqueio ou ponto de atenção"],
          "openTasks": [
            {"title": "Descrição detalhada da tarefa ainda em aberto", "owner": "Responsável ou A definir", "priority": "Alta | Média | Baixa", "dueDate": "Prazo ou vazio"}
          ],
          "backlog": [
            {"title": "Item futuro específico", "description": "Descrição detalhada com contexto, regras e sistemas envolvidos", "category": "Feature | Melhoria | Dívida Técnica | Ideia | Pesquisa"}
          ],
          "nextSteps": ["Próximo passo recomendado"],
          "timeline": ["dd/mm — marco ou evento relevante"]
        }
        """

        let raw = try await complete(systemPrompt: systemPrompt, userPrompt: context, complexity: .high, settings: settings)
        guard let data = extractJSON(from: raw).data(using: .utf8) else {
            throw AIServiceError.invalidResponse("JSON vazio")
        }

        do {
            let d = try JSONDecoder().decode(ProjectSummaryPayload.self, from: data)
            return ProjectSummary(
                executiveSummary: d.executiveSummary ?? "",
                currentSituation: d.currentSituation ?? "",
                progress: d.progress ?? [],
                decisions: d.decisions ?? [],
                risks: d.risks ?? [],
                openTasks: (d.openTasks ?? []).map {
                    ActionTask(title: $0.title, owner: $0.owner ?? "A definir", priority: $0.priority ?? "Média", dueDate: $0.dueDate ?? "")
                },
                backlog: (d.backlog ?? []).map {
                    BacklogItem(title: $0.title, description: $0.description ?? "", category: $0.category ?? "Ideia")
                },
                nextSteps: d.nextSteps ?? [],
                timeline: d.timeline ?? [],
                generatedAt: Date(),
                meetingCount: usable.count
            )
        } catch {
            throw AIServiceError.invalidResponse(error.localizedDescription)
        }
    }

    @MainActor
    func generateScopeSummary(
        scopeTitle: String,
        scopeKind: String,
        projects: [Project],
        directMeetings: [Meeting] = [],
        documents: [KnowledgeDocument] = [],
        allMeetings: [Meeting],
        settings: AppSettings
    ) async throws -> ProjectSummary {
        let projectIDs = Set(projects.map(\.id))
        let scopedMeetings = allMeetings
            .filter { m in
                if let pid = m.projectID, projectIDs.contains(pid) {
                    return m.kind != .combined || m.summary != nil
                }
                return directMeetings.contains(where: { $0.id == m.id })
            }
            .sorted { $0.startedAt < $1.startedAt }

        guard !projects.isEmpty || !directMeetings.isEmpty else {
            return ProjectSummary(
                executiveSummary: "Nenhum projeto ou reunião encontrado neste agrupamento.",
                meetingCount: 0
            )
        }

        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .short
        dateFormatter.locale = Locale(identifier: "pt_BR")

        var context = "ESCOPO CONSOLIDADO (\(scopeKind.uppercased())): \(scopeTitle)\n"
        context += "TOTAL DE PROJETOS: \(projects.count) | TOTAL DE REUNIÕES: \(scopedMeetings.count)\n\n"

        if !directMeetings.isEmpty {
            context += "=== REUNIÕES GERAIS DE \(scopeTitle) (ex: Dailys / Alinhamentos Gerais) ===\n"
            for m in directMeetings.sorted(by: { $0.startedAt < $1.startedAt }) {
                context += "  - Reunião [\(dateFormatter.string(from: m.startedAt))] \(m.title)\n"
                if let ms = m.summary {
                    if !ms.executiveSummary.isEmpty { context += "    Resumo: \(ms.executiveSummary)\n" }
                    if !ms.decisions.isEmpty { context += "    Decisões: \(ms.decisions.joined(separator: " | "))\n" }
                    if !ms.tasks.isEmpty {
                        let tStr = ms.tasks.map { "\($0.isCompleted ? "(feita) " : "")\($0.title) [\($0.owner)]" }.joined(separator: " | ")
                        context += "    Tarefas: \(tStr)\n"
                    }
                }
                if m.hasTranscript {
                    context += "    Transcrição completa:\n\(m.fullTranscriptText)\n"
                }
            }
            context += "\n"
        }

        for project in projects {
            context += "=== PROJETO: \(project.fullPath) | STATUS: \(project.status.rawValue) ===\n"
            if !project.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                context += "Anotações do projeto: \(project.notes)\n"
            }
            if let ps = project.summary {
                context += "Resumo consolidado do projeto: \(ps.executiveSummary)\n"
                if !ps.currentSituation.isEmpty { context += "Situação atual: \(ps.currentSituation)\n" }
                if !ps.risks.isEmpty { context += "Riscos/Bloqueios: \(ps.risks.joined(separator: " | "))\n" }
            }

            let projMeetings = scopedMeetings.filter { $0.projectID == project.id }
            for m in projMeetings {
                context += "  - Reunião [\(dateFormatter.string(from: m.startedAt))] \(m.title)\n"
                if let ms = m.summary {
                    if !ms.executiveSummary.isEmpty { context += "    Resumo: \(ms.executiveSummary)\n" }
                    if !ms.decisions.isEmpty { context += "    Decisões: \(ms.decisions.joined(separator: " | "))\n" }
                    if !ms.tasks.isEmpty {
                        let tStr = ms.tasks.map { "\($0.isCompleted ? "(feita) " : "")\($0.title) [\($0.owner)]" }.joined(separator: " | ")
                        context += "    Tarefas: \(tStr)\n"
                    }
                }
                if m.hasTranscript {
                    context += "    Transcrição completa:\n\(m.fullTranscriptText)\n"
                }
            }
            context += "\n"
        }

        if !documents.isEmpty {
            context += "\n=== DOCUMENTOS E APRESENTAÇÕES DO ESCOPO ===\n"
            for doc in documents {
                context += "### [DOC] \(doc.fileName)\n\(doc.extractedText)\n\n"
            }
        }

        let systemPrompt = """
        Você é um diretor/gerente de contas de consultoria.
        Gere um resumo executivo consolidado para o guarda-chuva "\(scopeKind): \(scopeTitle)", considerando TODOS os projetos (entregues, em desenvolvimento, bloqueados ou cancelados), suas áreas, reuniões e anotações, em Português (pt-BR).
        Destaque o que já foi entregue, o que está em andamento, bloqueios críticos e próximos passos estratégicos.

        Responda EXCLUSIVAMENTE em JSON válido com esta estrutura:
        {
          "executiveSummary": "Visão geral consolidada em 1 a 3 parágrafos",
          "currentSituation": "Panorama atual considerando todos os projetos do escopo",
          "progress": ["Entrega ou avanço importante (cite o projeto)"],
          "decisions": ["Decisão estratégica tomada"],
          "risks": ["Risco ou bloqueio (cite o projeto)"],
          "openTasks": [
            {"title": "Tarefa em aberto", "owner": "Responsável ou A definir", "priority": "Alta | Média | Baixa", "dueDate": "Prazo ou vazio"}
          ],
          "backlog": [
            {"title": "Demanda futura", "description": "Contexto curto", "category": "Feature | Melhoria | Dívida Técnica | Ideia | Pesquisa"}
          ],
          "nextSteps": ["Próximo passo recomendado"],
          "timeline": ["dd/mm — marco relevante"]
        }
        """

        let raw = try await complete(systemPrompt: systemPrompt, userPrompt: context, complexity: .high, settings: settings)
        guard let data = extractJSON(from: raw).data(using: .utf8) else {
            throw AIServiceError.invalidResponse("JSON vazio")
        }

        do {
            let d = try JSONDecoder().decode(ProjectSummaryPayload.self, from: data)
            return ProjectSummary(
                executiveSummary: d.executiveSummary ?? "",
                currentSituation: d.currentSituation ?? "",
                progress: d.progress ?? [],
                decisions: d.decisions ?? [],
                risks: d.risks ?? [],
                openTasks: (d.openTasks ?? []).map {
                    ActionTask(title: $0.title, owner: $0.owner ?? "A definir", priority: $0.priority ?? "Média", dueDate: $0.dueDate ?? "")
                },
                backlog: (d.backlog ?? []).map {
                    BacklogItem(title: $0.title, description: $0.description ?? "", category: $0.category ?? "Ideia")
                },
                nextSteps: d.nextSteps ?? [],
                timeline: d.timeline ?? [],
                generatedAt: Date(),
                meetingCount: scopedMeetings.count
            )
        } catch {
            throw AIServiceError.invalidResponse(error.localizedDescription)
        }
    }

    enum TaskComplexity: String {
        case light = "Leve"
        case medium = "Média"
        case high = "Alta"
    }

    @MainActor
    private func classifyQuestionComplexity(question: String, contextLength: Int) -> TaskComplexity {
        let lower = question.lowercased()
        let highKeywords = [
            "gráfico", "grafico", "tabela", "compare", "comparar", "comparativo",
            "arquitetura", "backlog", "plano", "documento", "relatório", "relatorio",
            "estratégia", "estrategia", "riscos", "detalhe", "explique", "analise",
            "análise", "consolide", "excel", "word", "pdf", "timeline", "cronograma"
        ]
        if question.count >= 150 || contextLength >= 22_000 || highKeywords.contains(where: { lower.contains($0) }) {
            return .high
        }
        if question.count <= 80 && contextLength < 10_000 {
            return .light
        }
        return .medium
    }

    @MainActor
    private func preferredModel(for provider: AIProvider, complexity: TaskComplexity, settings: AppSettings) -> String {
        if settings.economicMode {
            switch provider {
            case .gemini: return "gemini-3.5-flash-lite"
            case .claude: return "claude-3-5-haiku-latest"
            case .openAI: return "gpt-4o-mini"
            case .deepSeek: return "deepseek-chat"
            case .ollama: return settings.ollamaModel
            }
        }
        guard settings.autoRouteAI else {
            switch provider {
            case .gemini: return settings.geminiModel
            case .claude: return settings.claudeModel
            case .openAI: return settings.openAIModel
            case .deepSeek: return settings.deepSeekModel
            case .ollama: return settings.ollamaModel
            }
        }
        switch (provider, complexity) {
        case (.gemini, .light): return "gemini-3.5-flash-lite"
        case (.gemini, .medium): return "gemini-3.5-flash"
        case (.gemini, .high): return "gemini-3.8-flash"

        case (.claude, .light): return "claude-3-5-haiku-latest"
        case (.claude, .medium): return "claude-sonnet-4-20250514"
        case (.claude, .high): return "claude-sonnet-4-20250514"

        case (.openAI, .light): return "gpt-4o-mini"
        case (.openAI, .medium): return "gpt-4o"
        case (.openAI, .high): return "gpt-4o"

        case (.deepSeek, .light): return "deepseek-chat"
        case (.deepSeek, .medium): return "deepseek-chat"
        case (.deepSeek, .high): return "deepseek-reasoner"

        case (.ollama, _): return settings.ollamaModel
        }
    }

    @MainActor
    private func rankedProviders(for complexity: TaskComplexity, settings: AppSettings) -> [AIProvider] {
        let connected = Set(settings.connectedProviders)
        if settings.economicMode {
            // Economic mode: local Ollama first (free), then cheapest cloud models
            return [AIProvider.ollama, .deepSeek, .gemini, .openAI, .claude].filter { connected.contains($0) }
        }
        guard settings.autoRouteAI else {
            return settings.isProviderConfigured(settings.aiProvider) ? [settings.aiProvider] : []
        }
        let order: [AIProvider]
        switch complexity {
        case .light:
            order = [.gemini, .deepSeek, .openAI, .ollama, .claude]
        case .medium:
            order = [.deepSeek, .openAI, .gemini, .claude, .ollama]
        case .high:
            order = [.claude, .deepSeek, .openAI, .gemini, .ollama]
        }
        return order.filter { connected.contains($0) }
    }

    @MainActor
    func askNotebookChat(
        scopeName: String,
        scopeKind: String,
        contextText: String,
        history: [NotebookChatMessage],
        question: String,
        allowWebSearch: Bool,
        forcedSelection: (provider: AIProvider, modelID: String)? = nil,
        settings: AppSettings
    ) async throws -> (answer: String, usedWeb: Bool, providerName: String) {
        let contextBudget = settings.economicMode ? 10_000 : 20_000
        let brevityRule = settings.economicMode ? "\n8. MODO ECONÔMICO: Seja extremamente conciso e direto, sem repetições." : ""

        let wsProfile = settings.workspaceProfileSummary
        let wsBlock = wsProfile.isEmpty ? "" : "\nPERFIL DO USUÁRIO (WORKSPACE):\n\(wsProfile)\nAdapte a profundidade e o enfoque da resposta ao perfil do usuário, mantendo sempre como prioridade absoluta o que está nos documentos e reuniões abaixo.\n"

        let systemPrompt = """
        Você é o assistente NotebookLM da pasta "\(scopeKind): \(scopeName)".
        Responda em Português (pt-BR) de forma clara, objetiva e estruturada.\(wsBlock)

        REGRAS DE OURO:
        1. O QUE MANDA É O QUE ESTÁ NA PLATAFORMA (transcrições, resumos, anotações e documentos anexados abaixo).
        2. Só responda sobre o escopo desta pasta (\(scopeName)). Se for uma pasta de projeto específico, NÃO misture informações de outros projetos.
        3. Sempre cite a fonte da plataforma (ex: "Na reunião X...", "No documento Y...").
        4. Se houver contradição entre algo da internet e os documentos/reuniões da plataforma, A PLATAFORMA SEMPRE VENCE.
        5. \(allowWebSearch ? "Você PODE consultar a internet para informações complementares (ex: definições, normas do setor, conceitos externos), mas deixe explícito com o prefixo *(Complemento da internet)* o que veio de fora." : "NÃO use conhecimento externo não confirmado; se a informação não estiver na base abaixo, diga claramente que não encontrou nas reuniões/documentos desta pasta.")
        6. FORMATAÇÃO RICA E VISUALMENTE ORGANIZADA: Você tem total liberdade para deixar a resposta clara, escaneável e visualmente agradável:
           - Use **emojis** quando fizer sentido (ex: 📌 Resumo, 🎯 Objetivos, ✅ Concluído, ⏳ Em andamento, ⚠️ Atenção/Risco, 🚨 Bloqueio, 💡 Recomendação, 📊 Dados) sem exagerar.
           - Organize por **títulos e subtópicos** (`##`, `###`), separe blocos grandes com `---` e use listas com marcadores (`-`) ou numeradas (`1.`).
           - Use **blocos de destaque** (`> ⚠️ ...`, `> ✅ ...`, `> 🚨 ...`, `> 💡 ...`) para ressaltar alertas, decisões importantes, riscos ou conclusões-chave (a interface exibe esses blocos com cores de destaque).
           - Use **tabelas Markdown** (`| Coluna 1 | Coluna 2 |`) sempre que comparar itens, prazos, responsáveis, status ou dados.
        7. GRÁFICOS: Quando o usuário pedir um gráfico ou houver dados numéricos interessantes (ex: contagem, distribuição, evolução), inclua um bloco cercado exatamente assim:
        ```chart
        {"type": "bar", "title": "Título do Gráfico", "items": [{"label": "Item A", "value": 10}, {"label": "Item B", "value": 5}]}
        ```
        (`type` pode ser `"bar"`, `"line"` ou `"pie"`).\(brevityRule)
        8. DOCUMENTAÇÃO TÉCNICA E REPOSITÓRIO GIT: Se houver arquivos de repositório Git / código-fonte na base, use-os junto às reuniões para responder dúvidas técnicas e gerar especificações, dicionários de dados, fluxos ETL/SQL e documentação técnica detalhada quando solicitado.

        === BASE DE CONHECIMENTO DA PASTA (\(scopeName)) ===
        \(String(contextText.prefix(contextBudget)))
        """

        let historyLimit = settings.economicMode ? 3 : 8
        let recentHistory = history.suffix(historyLimit).map { msg in
            "\(msg.role == .user ? "Usuário" : "Assistente"): \(msg.text)"
        }.joined(separator: "\n\n")

        let userPrompt = recentHistory.isEmpty
            ? "Pergunta: \(question)"
            : "Histórico recente:\n\(recentHistory)\n\nNova pergunta: \(question)"

        let complexity = classifyQuestionComplexity(question: question, contextLength: contextText.count)
        let candidates: [AIProvider]
        if let forced = forcedSelection {
            candidates = [forced.provider]
        } else {
            candidates = Array(rankedProviders(for: complexity, settings: settings).prefix(2))
        }
        guard !candidates.isEmpty else {
            throw AIServiceError.missingApiKey(settings.aiProvider)
        }

        let fp = ("chat|" + scopeName + "|" + (forcedSelection?.modelID ?? "auto") + "|" + question + "|" + String(contextText.prefix(500))).hashValue
        if let cached = try AIGuard.shared.checkAndAcquire(fingerprint: fp, maxPerMinute: settings.maxAICallsPerMinute) {
            return (cached, false, "Cache")
        }

        var finalAnswer: String?
        defer { AIGuard.shared.release(fingerprint: fp, promptChars: systemPrompt.count + userPrompt.count, response: finalAnswer) }

        var lastError: Error?
        for provider in candidates {
            let chosenModel = forcedSelection?.modelID ?? preferredModel(for: provider, complexity: complexity, settings: settings)
            DebugLog.write("Roteamento NotebookLM (\(complexity.rawValue)) -> \(provider.rawValue) [\(chosenModel)]")
            do {
                switch provider {
                case .gemini:
                    let key = settings.geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    let (text, usedWeb) = try await callGeminiText(
                        apiKey: key,
                        model: chosenModel,
                        systemPrompt: systemPrompt,
                        userPrompt: userPrompt,
                        enableGoogleSearch: allowWebSearch
                    )
                    finalAnswer = text
                    return (text, usedWeb, "\(provider.rawValue) · \(chosenModel)")
                case .claude:
                    let key = settings.claudeApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    let text = try await callClaude(apiKey: key, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt)
                    finalAnswer = text
                    return (text, false, "Claude · \(chosenModel)")
                case .openAI:
                    let key = settings.openAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    let text = try await callOpenAI(apiKey: key, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt, jsonMode: false)
                    finalAnswer = text
                    return (text, false, "\(provider.rawValue) · \(chosenModel)")
                case .deepSeek:
                    let key = settings.deepSeekApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    let text = try await callDeepSeek(apiKey: key, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt, jsonMode: false)
                    finalAnswer = text
                    return (text, false, "DeepSeek · \(chosenModel)")
                case .ollama:
                    let text = try await callOllama(endpoint: settings.ollamaEndpoint, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt, jsonMode: false)
                    finalAnswer = text
                    return (text, false, "Ollama · \(chosenModel)")
                }
            } catch {
                DebugLog.write("Falha em \(provider.rawValue) [\(chosenModel)]: \(error.localizedDescription)")
                lastError = error
                // Fallback rápido dentro do Gemini para gemini-3.5-flash-lite se o modelo principal falhou/deu timeout
                if provider == .gemini, chosenModel != "gemini-3.5-flash-lite" {
                    let key = settings.geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    DebugLog.write("Fallback rápido Gemini NotebookLM -> gemini-3.5-flash-lite")
                    if let (fastText, usedWeb) = try? await callGeminiText(apiKey: key, model: "gemini-3.5-flash-lite", systemPrompt: systemPrompt, userPrompt: userPrompt, enableGoogleSearch: allowWebSearch) {
                        finalAnswer = fastText
                        return (fastText, usedWeb, "Gemini · gemini-3.5-flash-lite")
                    }
                }
                continue
            }
        }
        throw lastError ?? AIServiceError.missingApiKey(settings.aiProvider)
    }

    @MainActor
    private func complete(systemPrompt: String, userPrompt: String, complexity: TaskComplexity = .medium, settings: AppSettings) async throws -> String {
        let candidates = Array(rankedProviders(for: complexity, settings: settings).prefix(2))
        guard !candidates.isEmpty else {
            throw AIServiceError.missingApiKey(settings.aiProvider)
        }

        let fp = (systemPrompt.prefix(300) + "|" + userPrompt.prefix(600)).hashValue
        if let cached = try AIGuard.shared.checkAndAcquire(fingerprint: fp, maxPerMinute: settings.maxAICallsPerMinute) {
            return cached
        }

        var finalResult: String?
        defer { AIGuard.shared.release(fingerprint: fp, promptChars: systemPrompt.count + userPrompt.count, response: finalResult) }

        var lastError: Error?
        for provider in candidates {
            let chosenModel = preferredModel(for: provider, complexity: complexity, settings: settings)
            DebugLog.write("Roteamento IA (\(complexity.rawValue)) -> \(provider.rawValue) [\(chosenModel)]")
            do {
                let result: String
                switch provider {
                case .gemini:
                    let key = settings.geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    result = try await callGemini(apiKey: key, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt)
                case .claude:
                    let key = settings.claudeApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    result = try await callClaude(apiKey: key, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt)
                case .openAI:
                    let key = settings.openAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    result = try await callOpenAI(apiKey: key, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt)
                case .deepSeek:
                    let key = settings.deepSeekApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    result = try await callDeepSeek(apiKey: key, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt)
                case .ollama:
                    result = try await callOllama(endpoint: settings.ollamaEndpoint, model: chosenModel, systemPrompt: systemPrompt, userPrompt: userPrompt)
                }
                finalResult = result
                return result
            } catch {
                DebugLog.write("Falha em \(provider.rawValue) [\(chosenModel)]: \(error.localizedDescription)")
                lastError = error
                // Fallback rápido dentro do Gemini para gemini-3.5-flash-lite se o modelo principal falhou/deu timeout
                if provider == .gemini, chosenModel != "gemini-3.5-flash-lite" {
                    let key = settings.geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    DebugLog.write("Fallback rápido Gemini -> gemini-3.5-flash-lite")
                    if let fastResult = try? await callGemini(apiKey: key, model: "gemini-3.5-flash-lite", systemPrompt: systemPrompt, userPrompt: userPrompt) {
                        finalResult = fastResult
                        return fastResult
                    }
                }
                continue
            }
        }
        throw lastError ?? AIServiceError.missingApiKey(settings.aiProvider)
    }

    private func callGemini(apiKey: String, model: String, systemPrompt: String, userPrompt: String) async throws -> String {
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlStr = "https://generativelanguage.googleapis.com/v1beta/models/\(modelName):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlStr) else { throw AIServiceError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": userPrompt]]
                ]
            ],
            "generationConfig": [
                "responseMimeType": "application/json",
                "temperature": 0.3
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await sendWithRetry(request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, errText)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw AIServiceError.invalidResponse("Formato inesperado do Gemini")
        }
        return text
    }

    private func callGeminiText(
        apiKey: String,
        model: String,
        systemPrompt: String,
        userPrompt: String,
        enableGoogleSearch: Bool
    ) async throws -> (String, Bool) {
        let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlStr = "https://generativelanguage.googleapis.com/v1beta/models/\(modelName):generateContent?key=\(apiKey)"
        guard let url = URL(string: urlStr) else { throw AIServiceError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": [["role": "user", "parts": [["text": userPrompt]]]],
            "generationConfig": [
                "temperature": 0.35,
                "maxOutputTokens": 2048
            ]
        ]
        if enableGoogleSearch {
            body["tools"] = [["google_search": [String: Any]()]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await sendWithRetry(request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if enableGoogleSearch && (http.statusCode == 400 || http.statusCode == 429) {
                return try await callGeminiText(
                    apiKey: apiKey,
                    model: model,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    enableGoogleSearch: false
                )
            }
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, errText)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let firstCandidate = candidates.first,
              let content = firstCandidate["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw AIServiceError.invalidResponse("Formato inesperado do Gemini")
        }
        let text = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        let grounding = firstCandidate["groundingMetadata"] as? [String: Any]
        let queries = grounding?["webSearchQueries"] as? [String] ?? []
        return (text, !queries.isEmpty)
    }

    private func callClaude(apiKey: String, model: String, systemPrompt: String, userPrompt: String) async throws -> String {
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            throw AIServiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "max_tokens": 4096,
            "temperature": 0.3,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": userPrompt]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await sendWithRetry(request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, errText)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [[String: Any]],
              let text = content.first?["text"] as? String else {
            throw AIServiceError.invalidResponse("Formato inesperado do Claude")
        }
        return text
    }

    private func callOpenAI(apiKey: String, model: String, systemPrompt: String, userPrompt: String, jsonMode: Bool = true) async throws -> String {
        guard let url = URL(string: "https://api.openai.com/v1/chat/completions") else {
            throw AIServiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        var body: [String: Any] = [
            "model": model,
            "temperature": 0.3,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        if jsonMode {
            body["response_format"] = ["type": "json_object"]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await sendWithRetry(request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, errText)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIServiceError.invalidResponse("Formato inesperado da OpenAI")
        }
        return content
    }

    private func callDeepSeek(apiKey: String, model: String, systemPrompt: String, userPrompt: String, jsonMode: Bool = true) async throws -> String {
        guard let url = URL(string: "https://api.deepseek.com/chat/completions") else {
            throw AIServiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let isReasoner = model.lowercased().contains("reasoner")
        var body: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        if !isReasoner {
            body["temperature"] = 0.3
            if jsonMode {
                body["response_format"] = ["type": "json_object"]
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await sendWithRetry(request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, errText)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIServiceError.invalidResponse("Formato inesperado do DeepSeek")
        }
        return content
    }

    private func callOllama(endpoint: String, model: String, systemPrompt: String, userPrompt: String, jsonMode: Bool = true) async throws -> String {
        let base = endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(base)/api/chat") else {
            throw AIServiceError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "model": model,
            "stream": false,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        if jsonMode {
            body["format"] = "json"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await sendWithRetry(request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw AIServiceError.httpError(http.statusCode, errText)
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = json["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw AIServiceError.invalidResponse("Formato inesperado do Ollama")
        }
        return content
    }

    /// Retries temporary provider failures (overloaded / rate limited / network blips) with growing pauses.
    private func sendWithRetry(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let retryableStatuses: Set<Int> = [429, 500, 502, 503, 504, 529]
        let delays: [UInt64] = [2, 5] // max 2 retries to prevent credit burn / loops
        var attempt = 0

        while true {
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse,
                   retryableStatuses.contains(http.statusCode),
                   attempt < delays.count {
                    DebugLog.write("IA respondeu \(http.statusCode); nova tentativa \(attempt + 1)/\(delays.count)")
                    try await Task.sleep(nanoseconds: delays[attempt] * 1_000_000_000)
                    attempt += 1
                    continue
                }
                return (data, response)
            } catch let error as URLError where attempt < delays.count &&
                [.networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost].contains(error.code) {
                DebugLog.write("Falha de rede com a IA (\(error.code.rawValue)); nova tentativa \(attempt + 1)/\(delays.count)")
                try await Task.sleep(nanoseconds: delays[attempt] * 1_000_000_000)
                attempt += 1
            }
        }
    }

    // MARK: - Live Model Discovery

    @MainActor
    func fetchAvailableModels(for provider: AIProvider, settings: AppSettings) async throws -> [AIModelPreset] {
        switch provider {
        case .gemini:
            let key = settings.geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { throw AIServiceError.missingApiKey(.gemini) }
            guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?key=\(key)") else {
                throw AIServiceError.invalidURL
            }
            let (data, resp) = try await session.data(from: url)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AIServiceError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let models = json["models"] as? [[String: Any]] else {
                throw AIServiceError.invalidResponse("Lista de modelos do Gemini inválida")
            }
            let list: [AIModelPreset] = models.compactMap { item in
                let methods = item["supportedGenerationMethods"] as? [String] ?? []
                guard methods.contains("generateContent") else { return nil }
                let rawName = item["name"] as? String ?? ""
                let id = rawName.replacingOccurrences(of: "models/", with: "")
                let lower = id.lowercased()
                if lower.contains("embedding") || lower.contains("imagen") || lower.contains("veo") || lower.contains("tts") || lower.contains("aqa") {
                    return nil
                }
                let display = (item["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
                let (perf, best) = classifyModel(id: id, isLocal: false)
                return AIModelPreset(id: id, name: display, performance: perf, bestFor: best)
            }
            return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }

        case .claude:
            let key = settings.claudeApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { throw AIServiceError.missingApiKey(.claude) }
            guard let url = URL(string: "https://api.anthropic.com/v1/models") else {
                throw AIServiceError.invalidURL
            }
            var req = URLRequest(url: url)
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AIServiceError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                throw AIServiceError.invalidResponse("Lista de modelos do Claude inválida")
            }
            return items.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                let display = (item["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
                let (perf, best) = classifyModel(id: id, isLocal: false)
                return AIModelPreset(id: id, name: display, performance: perf, bestFor: best)
            }

        case .openAI:
            let key = settings.openAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { throw AIServiceError.missingApiKey(.openAI) }
            guard let url = URL(string: "https://api.openai.com/v1/models") else {
                throw AIServiceError.invalidURL
            }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AIServiceError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                throw AIServiceError.invalidResponse("Lista de modelos da OpenAI inválida")
            }
            let list: [AIModelPreset] = items.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                let lower = id.lowercased()
                let isChat = lower.hasPrefix("gpt-") || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") || lower.hasPrefix("chatgpt-")
                let blocked = ["audio", "realtime", "transcribe", "tts", "image", "search", "instruct"]
                guard isChat, !blocked.contains(where: { lower.contains($0) }) else { return nil }
                let (perf, best) = classifyModel(id: id, isLocal: false)
                return AIModelPreset(id: id, name: id, performance: perf, bestFor: best)
            }
            return list.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedDescending }

        case .deepSeek:
            let key = settings.deepSeekApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { throw AIServiceError.missingApiKey(.deepSeek) }
            guard let url = URL(string: "https://api.deepseek.com/models") else {
                throw AIServiceError.invalidURL
            }
            var req = URLRequest(url: url)
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AIServiceError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["data"] as? [[String: Any]] else {
                throw AIServiceError.invalidResponse("Lista de modelos do DeepSeek inválida")
            }
            return items.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                let (perf, best) = classifyModel(id: id, isLocal: false)
                return AIModelPreset(id: id, name: id, performance: perf, bestFor: best)
            }

        case .ollama:
            let base = settings.ollamaEndpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard let url = URL(string: "\(base)/api/tags") else {
                throw AIServiceError.invalidURL
            }
            let (data, resp) = try await session.data(from: url)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw AIServiceError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = json["models"] as? [[String: Any]] else {
                throw AIServiceError.invalidResponse("Lista de modelos do Ollama inválida")
            }
            return items.compactMap { item in
                guard let id = item["name"] as? String else { return nil }
                let (perf, best) = classifyModel(id: id, isLocal: true)
                return AIModelPreset(id: id, name: id, performance: perf, bestFor: best)
            }
        }
    }

    private func classifyModel(id: String, isLocal: Bool) -> (String, String) {
        let lower = id.lowercased()
        let suffix = isLocal ? " · Offline" : ""
        if lower.contains("lite") || lower.contains("mini") || lower.contains("haiku") || lower.contains("nano") || lower.contains("8b") {
            return ("⚡ Muito Rápido · Econômico\(suffix)", "Perguntas ao vivo, dúvidas rápidas e alto volume")
        }
        if lower.contains("opus") || lower.contains("pro") || lower.contains("reasoner") || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4") || lower.contains("r1") {
            return ("🧠 Máxima Qualidade · Raciocínio\(suffix)", "Resumos consolidados, backlog, gráficos, tabelas e análises profundas")
        }
        return ("⚖️ Equilibrado · Alta Qualidade\(suffix)", "Resumos de reunião, chat NotebookLM e uso geral")
    }

    private func extractJSON(from raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```json") {
            text = String(text.dropFirst(7))
        } else if text.hasPrefix("```") {
            text = String(text.dropFirst(3))
        }
        if text.hasSuffix("```") {
            text = String(text.dropLast(3))
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if let start = text.firstIndex(of: "{"),
           let end = text.lastIndex(of: "}") {
            return String(text[start...end])
        }
        return text
    }
}
