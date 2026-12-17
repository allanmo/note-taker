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

## Próximas fases

1. Resumo estruturado ao vivo com Claude Haiku 5.5 a cada ~4 min (macro pontos, perguntas, respostas, takeaways).
2. Ler suas anotações (`Anotações.md` da sessão) e o Case Resume pré-aula; marcar o que a aula confirmou ou derrubou.
3. Revisão final opcional com Claude Sonnet 5.5; flashcards no Mochi; tarefas no Todoist.
