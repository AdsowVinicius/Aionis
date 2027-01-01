# Banco no Aionis: importação de OFX e Open Finance

## O que já funciona hoje, sem contratar nada

Em **Conciliação → Importar extrato (OFX)** o cliente envia o arquivo baixado do
banco (OFX 1.x ou 2.x, até 5 MB). O Aionis reconhece a conta, grava as
movimentações sem duplicar e sugere a conciliação com os lançamentos. Nenhum
lançamento é criado sozinho, o arquivo não é guardado e não há cota nem custo.

O Open Finance (conexão automática) está pronto no código e **desligado**.

## 1. Contratar (ou pedir cotação)

O provedor padrão é a [Pluggy](https://pluggy.ai). O preço por conexão não é
publicado. Há relatos, não oficiais, de mensalidade mínima perto de R$ 2.500
([exemplo](https://www.tabnews.com.br/GuilhermeVieira/estou-desenvolvendo-um-app-de-financas-pessoais-e-nao-consigo-pagar-o-open-finance-pluggy-r2-5k-mes-belvo-r6k-mes-tecnospeed-r1-5k-de-entrada-r540)):
confirme antes de prometer o recurso a alguém.

Pergunte na cotação (à Pluggy e, como alternativa, à TecnoSpeed PlugBank):

- preço por conexão (ou por conta) e mensalidade mínima;
- conexão parada ou com erro continua sendo cobrada?
- quais bancos **pessoa física e jurídica/MEI** estão no Open Finance regulado;
- ambiente de teste gratuito e o que é preciso para liberar produção;
- contrato de operador de dados (LGPD) e onde os dados ficam.

A TecnoSpeed ainda **não está implementada**: exigiria uma classe nova
(`Aionis::Integrations::OpenFinance::...Provider`, seguindo o contrato em
`base.rb`) e um componente de conexão no navegador. O restante do app não muda.

## 2. Antes de ligar

- [ ] Atualizar a Política de Privacidade citando o parceiro de Open Finance.
- [ ] Fila de jobs persistente (Solid Queue) em produção: a Pluggy não reenvia um
      aviso que já respondemos com sucesso.
- [ ] Rotina diária `bin/rails billing:sync` agendada: é ela que encerra conexões
      de assinaturas vencidas.
- [ ] Decidir em quais planos entra e quanto custa (seção 6).
- [ ] Se houver Content-Security-Policy, liberar `cdn.pluggy.ai` (script) e
      `connect.pluggy.ai` (frame e conexões).

## 3. Variáveis de ambiente

| Variável | Para quê |
|----------|----------|
| `OPEN_FINANCE_PROVIDER` | `pluggy` liga; `null` (padrão) desliga |
| `PLUGGY_CLIENT_ID`, `PLUGGY_CLIENT_SECRET` | credenciais (painel da Pluggy). **O secret vence a cada 180 dias** |
| `PLUGGY_WEBHOOK_SECRET` | segredo que você inventa (ex.: `bin/rails secret`) e cadastra no painel |
| `PLUGGY_WEBHOOK_SIGNING_SECRET` | opcional: segredo de assinatura gerado no painel (`whsec_...`) |
| `OPEN_FINANCE_ENABLED` | chave geral: `false` desliga conexões e atualizações |
| `OPEN_FINANCE_MAX_CONNECTIONS` | bancos por espaço (padrão 3) |
| `PLUGGY_SANDBOX` | `true` mostra o banco de teste. Nunca em produção |
| `PLUGGY_BASE_URL`, `PLUGGY_CONNECT_URL`, `PLUGGY_WIDGET_URL`, `PLUGGY_TIMEOUT` | opcionais |

Pelo menos um dos dois segredos de webhook é obrigatório; se os dois estiverem
preenchidos, os dois precisam conferir. Sem nenhum, o webhook recusa tudo.

## 4. Webhook

No painel da Pluggy (Applications → Configure → Webhooks):

- URL: `https://SEU-DOMINIO/webhooks/pluggy`
- Eventos: todos (ou os `item/*` e `transactions/*`)
- Cabeçalho: `X-Webhook-Secret: <valor de PLUGGY_WEBHOOK_SECRET>`

Use uma **aplicação da Pluggy para teste e outra para produção**, cada uma com o
seu webhook.

## 5. Testar no Sandbox (no computador, antes de produção)

1. Crie a aplicação de teste no painel e preencha o `.env` com
   `OPEN_FINANCE_PROVIDER=pluggy`, as credenciais, `PLUGGY_SANDBOX=true` e
   `PLUGGY_WEBHOOK_SECRET`.
2. Para receber os avisos, abra um túnel HTTPS (ex.: `ngrok http 3000`) e
   cadastre a URL do túnel no webhook.
3. Dê a um espaço de teste um plano com Open Finance (`bin/rails console`, só no
   seu computador):

   ```ruby
   ws = Workspace.find(ID_DO_ESPACO)
   plan = Plan.find_by!(slug: "mei")
   plan.update!(includes_open_finance: true)
   sub = ws.subscription || ws.build_subscription(starts_at: Time.current)
   sub.update!(plan: plan, status: "active", trial_ends_at: nil, ends_at: 1.month.from_now)
   ```

4. Em **Conciliação → Conectar banco**, escolha o conector Sandbox:
   usuário `user-ok`, senha `password-ok`, código `123456`.
   Outros usuários simulam falhas (`user-locked`, `user-account-need-actions`;
   qualquer outro nome dá senha errada). Veja a
   [lista da Pluggy](https://docs.pluggy.ai/en/docs/guides/sandbox).
5. Confira: as movimentações aparecem; o erro mostra "Reconectar"; importar um
   OFX do mesmo período não duplica; "Desconectar" apaga o item no painel.

Os testes automatizados usam um provedor falso e não saem para a rede. O que
**só o Sandbox confirma**: o componente abrindo no navegador e os formatos reais
de resposta da Pluggy.

## 6. Ligar nos planos

1. Em `config/aionis/plans.yml`, `includes_open_finance: true` nos planos que
   terão o recurso (revise o preço: cada conexão custa).
2. `bin/rails db:seed`.
3. Anuncie na página de vendas só depois do teste em produção.

O botão **Conectar banco** aparece quando, ao mesmo tempo: a chave geral está
ligada, o provedor está configurado, o plano do espaço inclui Open Finance, não é
teste grátis (cartão cadastrado sem nenhum pagamento ainda conta como teste) e a
pessoa é dona do espaço.

## Como funciona

- **Conexões** (`Consent`): ativa, precisa de você (código/aprovação), acesso
  recusado, autorização vencida, cancelada no banco ou desconectada. Os estados
  com problema aparecem na tela e nas Pendências, com "Reconectar".
- **Avisos da Pluggy** (`OpenFinanceEvent`): autenticados, gravados uma vez por
  `eventId`, processados em job. O conteúdo não é confiado: o job consulta a
  Pluggy.
- **Sem duplicar**: cada movimentação guarda a chave do OFX e a da API. Contas
  são reconhecidas por banco, agência e número; se os formatos não baterem, pelas
  movimentações (ao menos 5 e 80% iguais).
- **Cancelamento e troca de plano**: quem cancela mantém a conexão até o fim do
  período pago; depois, ou ao rebaixar para um plano sem o recurso, ou ao apagar
  o espaço, o item é apagado na Pluggy. O que já foi importado fica.
- **Chave geral**: desligar não apaga conexões na Pluggy (e elas podem continuar
  sendo cobradas). Para encerrar o serviço de vez, tire o Open Finance dos planos
  e rode `bin/rails billing:sync` com a cobrança ligada.
- **Limites conhecidos**: movimentações pendentes (parcelas futuras) não são
  importadas; a sincronização busca os últimos 90 dias; duas movimentações de
  mesmo valor em dias vizinhos, vistas cada uma por uma origem só, podem ser
  tratadas como uma até a outra origem trazer a segunda.
- Se o cliente fechar a página no meio da conexão e o aviso não chegar, pode
  sobrar um item sem dono no painel da Pluggy. Vale conferir de vez em quando.

## Contratos usados (documentação da Pluggy)

[Autenticação](https://docs.pluggy.ai/en/docs/authentication) ·
[Connect token](https://docs.pluggy.ai/en/reference/auth/connect-token-create) ·
[Estados do item](https://docs.pluggy.ai/en/docs/connections/item-lifecycle) ·
[Contas](https://docs.pluggy.ai/en/reference/account/accounts-list) ·
[Transações por cursor](https://docs.pluggy.ai/en/reference/transaction/transactions-list-by-cursor) ·
[Webhooks](https://docs.pluggy.ai/en/docs/developer-tools/webhooks-ref)
