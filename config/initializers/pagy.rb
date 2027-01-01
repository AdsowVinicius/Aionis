# Listas em páginas. Página que não existe mais volta para a última.
require "pagy/extras/overflow"

Pagy::DEFAULT[:limit] = 50
Pagy::DEFAULT[:overflow] = :last_page
