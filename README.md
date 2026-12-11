# Investigação Secreta

## Conectar o banco Supabase

1. Abra o projeto Supabase e entre em **SQL Editor**.
2. Abra `supabase-setup.sql`, copie todo o conteúdo e cole no editor.
3. No SQL, substitua `TROQUE-ESTA-SENHA` por uma senha forte para a organizadora. Evite apóstrofos (`'`) nessa senha.
4. Execute o SQL uma vez.
5. Abra o site e entre com a senha definida no passo 3.

O site usa a chave pública `publishable` do projeto no navegador. As tabelas ficam privadas; o acesso é feito por funções do banco, que verificam a senha administrativa ou o código individual do participante. Nunca coloque uma chave `service_role` neste site.

Os dados e votos ficam no Supabase e são compartilhados entre dispositivos. Cada participante pode alterar o próprio voto; a contagem e os papéis são revelados somente pela organizadora.
