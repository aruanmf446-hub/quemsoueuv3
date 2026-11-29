# Revisão de tamanho e proporção das telas

A revisão partiu da galeria Diva Pop em 1917×827. O viewport continua usando a escala uniforme do Godot. Em janelas largas, o conteúdo de Biblioteca, Configurações, Amizades, Perfil e do lobby de Mata-Mata tem uma largura máxima e fica centralizado. A batalha continua usando o espaço disponível.

As cartas guardam a proporção das imagens, ocupam colunas proporcionais à área de rolagem e têm largura máxima. A descrição e os metadados ficam juntos. O leitor limita a largura da composição e mantém a navegação perto da carta. O cabeçalho das telas internas que exibem o player de música reserva espaço para os três controles.

## Evidências

- [Galeria Diva Pop em janela larga](diva-pop-largo.jpg)
- [Galeria e leitura em dois perfis de iPhone simulados](diva-pop-iphone.jpg)
- [Configurações antes e depois em 1917×827](configuracoes-largo.jpg)
- [Player de música no cabeçalho da História](historia-iphone.jpg)

As capturas do Diva Pop vêm da exportação de teste Godot Web 4.7.2 no Chromium. A fixture usa as cartas distribuídas e uma descrição de exemplo. Configurações e História foram capturadas no renderizador nativo do Godot. O Safari e o iPhone físico ficam pendentes.

A matriz de tamanhos foi verificada nas bases do jogo. O teste de iPhone também confirma que a carteira fica bloqueada na edição gratuita e continua auditando essa tela quando o comércio está habilitado.
