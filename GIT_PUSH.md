# Публикация на GitHub под аккаунтом SyntaxErrorGo

Оба аккаунта уже авторизованы в `gh` (`gh auth status`). Все команды выполнять из `/home/smkr/bd`.

```bash
# 1. Переключить gh на второй профиль
gh auth switch --user SyntaxErrorGo
gh auth status          # Active account: SyntaxErrorGo

# 2. Инициализировать репозиторий (имя пользователя/почта только для этого репозитория)
cd /home/smkr/bd
git init -b main
git config user.name "SyntaxErrorGo"
git config user.email "SyntaxErrorGo@users.noreply.github.com"

# 3. Первый коммит (исходные дампы и видео в репозиторий не кладём — см. .gitignore)
git add .
git commit -m "Практические задания по управлению системами телекоммуникаций: задания 1–5"

# 4. Создать репозиторий на GitHub и отправить
gh repo create telecomm-practice --public --source=. --remote=origin --push
```

Если позже нужно вернуться к основному аккаунту: `gh auth switch --user ilyayu-dante`.

Проверить, что пуш ушёл под нужным пользователем: `gh repo view --web` или `git remote -v`
(URL вида `https://github.com/SyntaxErrorGo/telecomm-practice.git`).
