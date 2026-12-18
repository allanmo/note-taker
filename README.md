# note taker

App para Mac que monta, ao vivo, um **mind map dos pontos de discussão** de uma aula do MBA, a partir de:

1. a fala da aula, transcrita 100% no Mac (SpeechTranscriber da Apple, macOS 26+, sem custo);
2. suas anotações, digitadas no próprio app;
3. o material da sessão no Obsidian (Case Resume pré-aula ou, sem ele, os PDFs).

A IA é o Claude Haiku 5.5: cerca de US$0,05 por aula de 1h15.

## A janela

| Minhas anotações | Transcrição ao vivo | Mind map da discussão |
|---|---|---|
| você digita; salva em `Session N/Anotações.md` | frases com horário; o trecho provisório aparece em cinza | pergunta central + cartões por tema com bullets, preparação × aula, takeaways, dúvidas |

Tudo fica na pasta da sessão, dentro de `Claude generated/`:
- `Transcrição da aula (Session N) - dd-mm-aa.md`
- `Mind map da aula (Session N) - dd-mm-aa.md` (diagrama Mermaid `mindmap` + bullets aninhados, abre direto no Obsidian)

Se fechar e reabrir o app no mesmo dia, o mind map continua de onde parou.

## Rodar

```bash
cd "<pasta note-taker>"
swift build -c release --scratch-path ~/.cache/note-taker-build   # build fora do iCloud
~/.cache/note-taker-build/release/NoteTaker
```

1. **Escolher sessão…** e aponte para a pasta `Session N` da aula.
2. **Começar** quando a aula iniciar. O mind map atualiza a cada 3 min (ou em **Atualizar agora**).
3. **Encerrar** (⌘.) no fim: sai a versão final e o custo da aula na barra de baixo.

Na primeira vez: o macOS pede o microfone (para o Terminal) e baixa o modelo de fala em inglês.

**Chave da API** fica no Keychain, nunca em arquivo:

```bash
security add-generic-password -a "$USER" -s note-taker-anthropic -w
```

Se o macOS perguntar se o app pode ler o Keychain, clique em "Sempre permitir".

## Próximos passos

- Empacotar como `.app` de verdade (ícone, abrir pelo Launchpad).
- Sugerir a sessão de hoje pelo calendário do term.
- Revisão final com um modelo melhor; flashcards no Mochi; tarefas no Todoist.
