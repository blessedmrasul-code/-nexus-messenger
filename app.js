(() => {
  "use strict";

  const $ = (selector, root = document) => root.querySelector(selector);
  const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));

  const seedChats = [
    {
      id: "amina", name: "Амина", handle: "@amina", avatar: "А", avatarClass: "avatar-a",
      status: "в сети", description: "Личная переписка в Nexus Messenger.", type: "personal", unread: 2, time: "12:42",
      messages: [
        { from: "them", text: "Привет! Как тебе идея нашего нового мессенджера?", time: "12:35" },
        { from: "me", text: "Выглядит интересно. Хочу увидеть, каким получится интерфейс ✨", time: "12:37" },
        { from: "them", text: "Мне нравится, что можно будет настраивать всё под себя.", time: "12:39" },
        { from: "them", text: "И подарки с собственной валютой Lunara — это необычно 🌙", time: "12:42" }
      ]
    },
    {
      id: "kurban", name: "Курбан", handle: "@kurban", avatar: "К", avatarClass: "avatar-k",
      status: "был недавно", description: "Личная переписка.", type: "personal", unread: 0, time: "12:18",
      messages: [
        { from: "them", text: "Проверю серверную часть и авторизацию.", time: "12:12" },
        { from: "me", text: "Отлично. Пока делаем отдельные части проекта.", time: "12:18" }
      ]
    },
    {
      id: "rasul", name: "Расул", handle: "@rasul", avatar: "Р", avatarClass: "avatar-r",
      status: "был недавно", description: "Личная переписка.", type: "personal", unread: 0, time: "11:54",
      messages: [
        { from: "them", text: "Когда будет первая сборка, прогоню основные сценарии.", time: "11:54" }
      ]
    },
    {
      id: "team", name: "Nexus Team", handle: "@nexus_team", avatar: "N", avatarClass: "avatar-team",
      status: "5 участников", description: "Рабочая группа проекта Nexus Messenger.", type: "groups", unread: 4, time: "11:30",
      messages: [
        { from: "them", text: "Добро пожаловать в рабочую группу Nexus!", time: "10:20" },
        { from: "them", text: "Здесь будем обсуждать ход разработки и тестирование.", time: "11:30" }
      ]
    },
    {
      id: "updates", name: "Nexus Updates", handle: "@nexus_updates", avatar: "N", avatarClass: "avatar-news",
      status: "канал", description: "Новости и обновления проекта.", type: "groups", unread: 0, time: "Вчера",
      messages: [
        { from: "them", text: "Nexus Messenger начинает свой путь. Следите за обновлениями.", time: "Вчера" }
      ]
    }
  ];

  const storageKey = "nexus-ui-preview-v1";
  let chats = seedChats;
  let activeId = "amina";
  let currentFilter = "all";
  let toastTimer = 0;
  const settingsKey = "nexus-ui-settings-v1";
  let settings = { name: "Б", theme: "dark" };
  try { settings = { ...settings, ...(JSON.parse(localStorage.getItem(settingsKey) || "{}")) }; } catch {}
  if (settings.theme === "light") document.body.classList.add("light-preview");

  try {
    const saved = localStorage.getItem(storageKey);
    if (saved) {
      const parsed = JSON.parse(saved);
      if (Array.isArray(parsed) && parsed.length) chats = parsed;
    }
  } catch (error) {
    console.warn("Nexus preview: local data could not be restored.", error);
  }

  const escapeHTML = (value) => String(value).replace(/[&<>"']/g, (char) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
  })[char]);

  const activeChat = () => chats.find((chat) => chat.id === activeId) || chats[0];

  function save() {
    try {
      localStorage.setItem(storageKey, JSON.stringify(chats));
    } catch (error) {
      console.warn("Nexus preview: local data could not be saved.", error);
      showToast("Не удалось сохранить данные в браузере");
    }
  }

  function showToast(message) {
    const toast = $("#toast");
    toast.textContent = message;
    toast.classList.add("visible");
    window.clearTimeout(toastTimer);
    toastTimer = window.setTimeout(() => toast.classList.remove("visible"), 2500);
  }

  function initials(name) {
    return name.trim().slice(0, 1).toUpperCase() || "?";
  }

  function getLastMessage(chat) {
    const last = chat.messages[chat.messages.length - 1];
    return last ? last.text : "Пока нет сообщений";
  }

  function renderChats() {
    const query = $("#chatSearch").value.trim().toLocaleLowerCase("ru");
    const visible = chats.filter((chat) => {
      const matchesQuery = [chat.name, chat.handle, getLastMessage(chat)].join(" ").toLocaleLowerCase("ru").includes(query);
      const matchesFilter = currentFilter === "all" || chat.type === currentFilter;
      return matchesQuery && matchesFilter;
    });

    $("#chatCount").textContent = String(visible.length).padStart(2, "0");
    $("#chatList").innerHTML = visible.length ? visible.map((chat) => {
      const active = chat.id === activeId ? " active" : "";
      const unread = chat.unread ? '<span class="chat-unread">' + chat.unread + '</span>' : "";
      return '<button class="chat-item' + active + '" data-chat-id="' + escapeHTML(chat.id) + '" role="listitem">' +
        '<span class="avatar ' + escapeHTML(chat.avatarClass) + '">' + escapeHTML(chat.avatar) + '</span>' +
        '<span class="chat-copy"><span class="chat-copy-top"><strong>' + escapeHTML(chat.name) + '</strong><span class="chat-time">' + escapeHTML(chat.time) + '</span></span>' +
        '<span class="chat-copy-bottom"><span class="chat-preview">' + escapeHTML(getLastMessage(chat)) + '</span>' + unread + '</span></span></button>';
    }).join("") : '<div class="empty-state"><strong>Ничего не найдено</strong><span>Измените запрос или выберите другой фильтр.</span></div>';

    $$(".chat-item", $("#chatList")).forEach((button) => {
      button.addEventListener("click", () => selectChat(button.dataset.chatId));
    });
  }

  function renderMessages() {
    const chat = activeChat();
    if (!chat) return;
    $("#messagesList").innerHTML = chat.messages.map((message) => {
      const outgoing = message.from === "me";
      const idx = chat.messages.indexOf(message);
      const bubble = '<div class="message-bubble"><div class="message-text">' + escapeHTML(message.text) + (message.edited ? ' <small>(изменено)</small>' : '') + '</div>' +
        (outgoing ? '<div class="message-actions"><button class="message-action" data-action="edit" data-index="' + idx + '">Изменить</button><button class="message-action" data-action="delete" data-index="' + idx + '">Удалить</button></div>' : '') +
        '<div class="message-meta"><span>' + escapeHTML(message.time) + '</span>' +
        (outgoing ? '<span class="read-mark" aria-label="Доставлено">✓✓</span>' : '') + '</div></div>';
      return '<article class="message-row' + (outgoing ? " outgoing" : "") + '">' +
        (outgoing ? "" : '<span class="message-avatar ' + escapeHTML(chat.avatarClass) + '">' + escapeHTML(chat.avatar) + '</span>') +
        bubble + '</article>';
    }).join("");
    $(".message-action", $("#messagesList")).forEach((button) => {
      button.addEventListener("click", () => {
        const index = Number(button.dataset.index);
        const message = chat.messages[index];
        if (!message) return;
        if (button.dataset.action === "delete") {
          if (!window.confirm("Удалить локальное сообщение?")) return;
          chat.messages.splice(index, 1);
          renderActiveChat(); renderChats(); save(); showToast("Сообщение удалено");
        } else {
          const edited = window.prompt("Изменить сообщение:", message.text);
          if (edited === null) return;
          if (!edited.trim()) { showToast("Пустое сообщение нельзя сохранить"); return; }
          message.text = edited.trim(); message.edited = true;
          renderActiveChat(); renderChats(); save(); showToast("Сообщение изменено");
        }
      });
    });
    const area = $("#messagesArea");
    area.scrollTop = area.scrollHeight;
  }

  function renderActiveChat() {
    const chat = activeChat();
    if (!chat) return;
    $("#activeName").textContent = chat.name;
    $("#activeStatus").textContent = chat.status;
    $("#activeAvatar").textContent = chat.avatar;
    $("#activeAvatar").className = "avatar " + chat.avatarClass;
    $("#detailsAvatar").textContent = chat.avatar;
    $("#detailsAvatar").className = "avatar details-avatar " + chat.avatarClass;
    $("#detailsName").textContent = chat.name;
    $("#detailsHandle").textContent = chat.handle;
    $("#detailsStatus").textContent = chat.status;
    $("#detailsDescription").textContent = chat.description;
    $("#muteButton").innerHTML = '<span>◌</span>' + (chat.muted ? "Включить уведомления" : "Отключить уведомления");
    renderMessages();
  }

  function selectChat(id) {
    const chat = chats.find((item) => item.id === id);
    if (!chat) return;
    activeId = id;
    chat.unread = 0;
    $("#app").classList.add("chat-open");
    $("#app").classList.remove("details-open");
    renderActiveChat();
    renderChats();
    save();
  }

  function sendMessage(event) {
    event.preventDefault();
    const input = $("#messageInput");
    const text = input.value.trim();
    if (!text) return;
    const chat = activeChat();
    if (!chat) return;
    const now = new Date();
    const time = now.toLocaleTimeString("ru-RU", { hour: "2-digit", minute: "2-digit" });
    chat.messages.push({ from: "me", text, time });
    chat.time = time;
    input.value = "";
    renderActiveChat();
    renderChats();
    save();
    input.focus();
  }

  function addContact(event) {
    event.preventDefault();
    const name = $("#newContactName").value.trim();
    const handleInput = $("#newContactHandle").value.trim().replace(/^@/, "");
    if (!name) return;
    const id = "local-" + Date.now().toString(36);
    const handle = handleInput ? "@" + handleInput : "@new_contact";
    chats.unshift({
      id, name, handle, avatar: initials(name), avatarClass: "avatar-news",
      status: "локальный контакт", description: "Демонстрационный локальный чат.",
      type: "personal", unread: 0, time: "Сейчас", messages: []
    });
    $("#newChatDialog").close();
    $("#newChatForm").reset();
    currentFilter = "all";
    $$(".filter-chip").forEach((chip) => chip.classList.toggle("selected", chip.dataset.filter === "all"));
    $("#chatSearch").value = "";
    selectChat(id);
    showToast("Чат создан только в этом браузере");
  }

  $("#messageForm").addEventListener("submit", sendMessage);
  $("#chatSearch").addEventListener("input", renderChats);
  $("#newChatButton").addEventListener("click", () => $("#newChatDialog").showModal());
  $("#newChatForm").addEventListener("submit", addContact);
  $("#backToList").addEventListener("click", () => $("#app").classList.remove("chat-open"));
  $("#detailsButton").addEventListener("click", () => $("#app").classList.add("details-open"));
  $("#personDetails").addEventListener("click", () => $("#app").classList.add("details-open"));
  $("#closeDetails").addEventListener("click", () => $("#app").classList.remove("details-open"));
  $("#callButton").addEventListener("click", () => showToast("Голосовые и видеозвонки запланированы на следующий этап"));
  $("#searchInChat").addEventListener("click", () => {
    const input = $("#chatSearch");
    input.focus();
    showToast("Введите имя или текст в поиске слева");
  });
  $("#attachButton").addEventListener("click", () => $("#fileInput").click());
  $("#fileInput").addEventListener("change", (event) => {
    const file = event.target.files && event.target.files[0];
    if (file) showToast("Файл выбран: " + file.name + ". Загрузка пока не подключена.");
    event.target.value = "";
  });
  $("#emojiButton").addEventListener("click", () => {
    const input = $("#messageInput");
    input.value += " 😊";
    input.focus();
  });
  $("#addStoryButton").addEventListener("click", () => $("#storyDialog").showModal());
  $("#ownStory").addEventListener("click", () => $("#storyDialog").showModal());
  $("#profileButton").addEventListener("click", () => {
    $("#displayName").value = settings.name || "";
    $("#themeSelect").value = settings.theme || "dark";
    $("#settingsDialog").showModal();
  });
  $("#settingsForm").addEventListener("submit", (event) => {
    event.preventDefault();
    settings.name = $("#displayName").value.trim() || "Б";
    $("#profileButton .avatar").textContent = settings.name.slice(0,1).toUpperCase();
    settings.theme = $("#themeSelect").value;
    document.body.classList.toggle("light-preview", settings.theme === "light");
    try { localStorage.setItem(settingsKey, JSON.stringify(settings)); } catch {}
    $("#settingsDialog").close();
    showToast("Настройки сохранены");
  });
  $("#resetPreviewButton").addEventListener("click", () => {
    if (!window.confirm("Удалить сохранённые демонстрационные чаты и настройки?")) return;
    try { localStorage.removeItem(storageKey); localStorage.removeItem(settingsKey); } catch {}
    window.location.reload();
  });
  $("#muteButton").addEventListener("click", () => {
    const chat = activeChat();
    if (!chat) return;
    chat.muted = !chat.muted;
    $("#muteButton").innerHTML = '<span>◌</span>' + (chat.muted ? "Включить уведомления" : "Отключить уведомления");
    save();
    showToast(chat.muted ? "Уведомления отключены (локально)" : "Уведомления включены (локально)");
  });
  $("#clearButton").addEventListener("click", () => {
    const chat = activeChat();
    if (!chat) return;
    if (!window.confirm("Очистить локальную историю этого чата в демонстрационном макете?")) return;
    chat.messages = [];
    renderActiveChat();
    renderChats();
    save();
    showToast("Локальная история очищена");
  });

  $$(".filter-chip").forEach((chip) => {
    chip.addEventListener("click", () => {
      currentFilter = chip.dataset.filter;
      $$(".filter-chip").forEach((item) => item.classList.toggle("selected", item === chip));
      renderChats();
    });
  });

  $$(".rail-button").forEach((button) => {
    button.addEventListener("click", () => {
      $$(".rail-button").forEach((item) => item.classList.toggle("active", item === button));
      const view = button.dataset.view;
      if (view === "chats") return;
      if (view === "contacts") {
        currentFilter = "personal";
        $(".filter-chip").forEach((chip) => chip.classList.toggle("selected", chip.dataset.filter === "personal"));
        renderChats();
        showToast("Показаны личные переписки");
      } else if (view === "settings") {
        $("#profileButton").click();
      } else if (view === "calls") {
        showToast("Звонки пока не подключены");
      }
    });
  });

  document.addEventListener("keydown", (event) => {
    if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === "k") {
      event.preventDefault();
      $("#chatSearch").focus();
    }
    if (event.key === "Escape") $("#app").classList.remove("details-open");
  });

  $("#profileButton .avatar").textContent = settings.name ? settings.name.slice(0,1).toUpperCase() : "Б";
  renderChats();
  renderActiveChat();
})();