# note taker

Resumo ao vivo de aulas no Mac: transcrição on-device (SpeechTranscriber, macOS 26+) + Claude, gravando no Obsidian.

## Fase 0: transcrição ao vivo (sem IA, custo zero)

Transcreve o microfone e grava cada frase finalizada, com carimbo de tempo, num `.md`.
O Obsidian mostra o arquivo crescendo em tempo real.

```bash
cd "<pasta note-taker>"
# o build fica fora do iCloud para não sincronizar lixo
swift build -c release --scratch-path ~/.cache/note-taker-build

~/.cache/note-taker-build/release/Transcribe \
  "~/Library/Mobile Documents/iCloud~md~obsidian/Documents/vida/01 Carreira/MBA IESE/4th term/<Disciplina>/Session N/Claude generated/Transcrição.md"
```

- Na primeira vez o macOS pede acesso ao microfone para o Terminal. Aceite.
- Na primeira vez também baixa o modelo de fala em inglês da Apple.
- `--locale pt-BR` troca o idioma (padrão `en-US`).
- `Ctrl+C` encerra e salva o último trecho.

## Fase 1: resumo ao vivo com Claude (~US$0,03–0,05 por aula)

Com `--session`, o app grava a transcrição e mantém um resumo estruturado dentro de `Session N/Claude generated/`:

- `Transcrição da aula (Session N) - dd-mm-aa.md`: frases com horário.
- `Resumo ao vivo (Session N) - dd-mm-aa.md`: atualizado a cada 4 min com Claude Haiku 5.5 (macro pontos, perguntas e respostas, frameworks, preparação × aula, takeaways). No Ctrl+C sai a versão final.

O resumidor lê:
- **Suas anotações:** `Session N/Anotações.md` (escreva no Obsidian durante a aula; `--notes` troca o arquivo).
- **Material:** os resumos pré-aula `.md` em `Claude generated/` (Case Resume). Se não houver, o texto dos PDFs da sessão.

```bash
S=~/Library/Mobile\ Documents/iCloud~md~obsidian/Documents/vida/01\ Carreira/MBA\ IESE/4th\ term
~/.cache/note-taker-build/release/Transcribe --session "$S/<Disciplina> - TF/Session N"
```

Opções: `--every 4` (minutos entre atualizações), `--no-ai` (só transcrição), `--locale en-US`.

**Chave da API:** fica no Keychain, nunca em arquivo:

```bash
security add-generic-password -a "$USER" -s note-taker-anthropic -w
```

Na primeira chamada o macOS pode perguntar se `Transcribe` pode ler o Keychain: clique em "Sempre permitir".
Ao fim da aula o terminal mostra os tokens usados e o custo estimado.

## Próximas fases

2. App com janela (menu bar) e escolha da aula pelo calendário do term.
3. Revisão final opcional com Claude Sonnet 5.5; flashcards no Mochi; tarefas no Todoist.
