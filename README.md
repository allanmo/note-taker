# note taker

App para Mac que monta, ao vivo, um **mind map dos pontos de discussão** de uma aula do MBA, a partir de:

1. a fala da aula, transcrita 100% no Mac (SpeechTranscriber da Apple, macOS 26+, sem custo);
2. suas anotações, digitadas no próprio app;
3. o material da sessão no Obsidian (Case Resume pré-aula ou, sem ele, os PDFs).

A IA é o Claude Haiku 5.5: cerca de US$0,05 por aula de 1h15.

## Modos

| Modo | Para quê | Onde salva | Contexto para a IA |
|---|---|---|---|
| **Aula** | aula do MBA | `Session N/Claude generated/` | Case Resume pré-aula ou PDFs da sessão |
| **Estudo** | estudar sozinho explicando em voz alta | na pasta escolhida, com data e hora no nome | notas `.md` e PDFs da pasta |
| **Reflexão** | pensar em voz alta e organizar as ideias | na pasta escolhida, com data e hora no nome | nenhum |

Cada modo organiza o mapa de um jeito: Aula por temas da discussão (com preparação × aula), Estudo por conceitos (com lacunas e erros de explicação ⚡️), Reflexão por dimensões do pensamento (insights ✨, tensões ⚡️, próximos passos ➡️, perguntas para continuar).

**Frequência da IA:** no ⏲ da barra de cima, de 30 s a 10 min, com o custo estimado por hora ao lado (fala contínua; fica mais preciso depois das primeiras leituras). Padrões: Aula 3 min, Estudo 2 min, Reflexão 1 min. Dá para mudar durante a sessão e sempre existe o **Atualizar agora**.

## A janela

| Minhas anotações | Transcrição ao vivo | Mind map da discussão |
|---|---|---|
| Markdown com bullets: Tab/Shift+Tab recuam, Enter continua a lista, ⌘B negrito, ⌘L bullet, ⌘⇧L checkbox, ⌘1/⌘2 títulos; salva em `Session N/Anotações.md` | idioma escolhido no 🌐 da barra; frases com horário; o trecho provisório aparece em cinza | mapa mental de verdade (raiz no centro, ramos dos dois lados), com zoom (pinça, ⌘+ / ⌘−) e rolagem; pontos novos em amarelo ("NOVO"), os da rodada anterior em amarelo-claro, e o ramo em discussão agora com 🔥. Aba "Takeaways e preparação" ao lado |

Tudo fica na pasta da sessão, dentro de `Claude generated/`:
- `Transcrição da aula (Session N) - dd-mm-aa.md`
- `Mind map da aula (Session N) - dd-mm-aa.md` (diagrama Mermaid `mindmap` + bullets aninhados, abre direto no Obsidian)

## Continuar um tema em outro dia

**Continuar tema…** lista os mapas salvos (Aula, Estudo e Reflexão) em todo o vault, com busca. Escolha um e aperte **Começar**: o mapa cresce a partir do que já existia, nos mesmos arquivos.

- **Transcrição:** cada gravação vira uma seção `## Continuação: <data e hora>` no mesmo arquivo.
- **Anotações:** as novas ficam embaixo de um título com a data de hoje.
- **Mapa:** os horários passam a mostrar o dia (`[18/12 00:12]`).
- Se você editou o `.md` do mapa no Obsidian, o app guarda uma cópia antes de continuar, porque ele reescreve esse arquivo a cada leitura.

## Rodar

**Pelo Xcode:** abra `NoteTaker.xcodeproj` e aperte ⌘R.

**Instalar em Aplicativos** (para abrir pelo Launchpad/Spotlight sem o Xcode):

```bash
./install.sh
```

Uso:
1. **Escolher sessão…** e aponte para a pasta `Session N` da aula.
2. **Começar** quando a aula iniciar. O mind map atualiza a cada 3 min (ou em **Atualizar agora**).
3. **Encerrar** (⌘.) no fim: sai a versão final e o custo da aula na barra de baixo.

Na primeira vez o macOS pede o microfone e baixa o modelo de fala em inglês.

**Chave da API** fica no Keychain, nunca em arquivo:

```bash
security add-generic-password -a "$USER" -s note-taker-anthropic -w
```

Se o macOS perguntar se o app pode ler o Keychain, clique em "Sempre permitir".

## Próximos passos

- Empacotar como `.app` de verdade (ícone, abrir pelo Launchpad).
- Sugerir a sessão de hoje pelo calendário do term.
- Revisão final com um modelo melhor; flashcards no Mochi; tarefas no Todoist.
