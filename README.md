<p align="center">
  <img src="Icon/preview.png" width="128" alt="Ícone do Mosaico">
</p>

<h1 align="center">Mosaico</h1>

<p align="center">
  Várias janelas lado a lado ou empilhadas no Mac, com divisórias para ajustar.<br>
  Como a tela cheia dividida do macOS, sem o limite de dois apps.
</p>

<p align="center">
  <a href="https://github.com/paulovictordsz/mosaico/releases/latest/download/Mosaico.dmg"><b>Baixar o Mosaico para Mac</b></a>
</p>

![Três janelas organizadas pelo Mosaico](docs/mosaico.png)

## O que ele faz

- **Desenhos prontos.** Doze formas de dividir a tela: lado a lado, uma em cima da outra, uma grande com duas empilhadas, grades.
- **Arrastar para encaixar.** Arraste qualquer janela sobre a tela organizada: as zonas aparecem demarcadas e a janela se encaixa onde você soltar.
- **Divisórias que movem tudo junto.** Puxe a divisória (ou a borda de uma janela) e as vizinhas se ajustam ao mesmo tempo.
- **Lembra do seu jeito.** Cada desenho guarda as proporções que você deixou por último.
- **Respeita o Dock.** A área organizada acompanha o Dock e a barra de menus.
- **Atualiza sozinho.** Quando sai uma versão nova, o menu avisa e um clique instala.

| Escolha o desenho | Arraste para encaixar |
| --- | --- |
| ![Grade de desenhos no menu](docs/menu.png) | ![Zonas demarcadas durante o arrasto](docs/arrastar.png) |

<sub>As imagens desta página são ilustrações geradas pelo próprio app, com janelas de exemplo.</sub>

## Instalar

1. [Baixe o Mosaico.dmg](https://github.com/paulovictordsz/mosaico/releases/latest/download/Mosaico.dmg) e abra.
2. Arraste o **Mosaico** para **Aplicativos**.
3. Abra o Mosaico. Na primeira vez o macOS avisa que não conseguiu verificar o app, porque ele não passa pela notarização da Apple. Vá em **Ajustes do Sistema > Privacidade e Segurança**, role até o aviso sobre o Mosaico e clique em **Abrir Mesmo Assim**.
4. Siga a tela de boas-vindas: ela mostra o que falta e já deixa escolher o primeiro desenho.

<p align="center">
  <img src="docs/boas-vindas.png" width="420" alt="Tela de boas-vindas do Mosaico">
</p>

O Mosaico precisa de duas coisas para funcionar:

- **Permissão de Acessibilidade**, que é o que deixa um app mover e redimensionar as janelas dos outros.
- **Stage Manager desligado**, porque ele reorganiza as janelas por conta própria.

Requer macOS 13 ou mais novo.

## Como usar

1. Deixe na tela as janelas que você quer organizar.
2. Clique no ícone do Mosaico na barra de menus e escolha um desenho.
3. Arraste outras janelas para dentro:
   - no **miolo** de uma zona, a janela entra nela (se a zona estiver ocupada por outra janela do mosaico, as duas trocam de lugar);
   - perto da **borda** de uma zona, ela divide a zona na vertical ou na horizontal;
   - na **borda da tela**, ela ocupa aquele lado inteiro.
4. Puxe as divisórias para ajustar; duplo clique numa divisória iguala os tamanhos.
5. Arraste uma janela para outra tela para tirá-la do mosaico.

### Atalhos

| Atalho | Ação |
| --- | --- |
| ⌃⌥⌘ 1 a 9 | Aplica um dos nove primeiros desenhos |
| ⌃⌥⌘ R | Gira as janelas entre as zonas |
| ⌃⌥⌘ E | Iguala os tamanhos |
| ⌃⌥⌘ 0 | Desfaz o mosaico e devolve as janelas ao lugar |

## O que ele não é

O Mosaico não altera a tela cheia nativa do macOS; esse modo é fechado e não aceita mais de dois apps. Ele organiza as janelas numa área de trabalho comum, com fundo preto, o que dá o mesmo resultado na prática. Janelas que já estão em tela cheia nativa não entram.

## Compilar

Só precisa das Command Line Tools do Xcode.

```bash
./build.sh
```

O app sai em `Mosaico.app`. Para conferir o motor de layout:

```bash
./Mosaico.app/Contents/MacOS/Mosaico --selftest
```

---

<p align="center">Desenvolvido por <a href="https://withpaulo.com">withpaulo.com</a></p>
