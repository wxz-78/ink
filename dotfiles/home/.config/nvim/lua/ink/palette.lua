-- Ink · paleta
-- Todos los valores salen de tu dotfile (foot.ini, fish/config.fish, gtk.css, labwc themerc y fuzzel.ini):
-- cromo nocturno Y2K (plata y acero azulado) con un solo acento «sello»; la jerarquía se marca con brillo,
-- negrita, cursiva y subrayado, y `ink_semantic` añade tonos holo apagados solo para estados.
local M = {}

M.c = {
  -- Superficies
  bg = "#0b1020", -- foot: background · fuzzel: background
  bg_dark = "#0b1020", -- gtk: view_bg · barras laterales y línea de estado
  bg_float = "#161c2c", -- gtk: card_bg / headerbar · ventanas flotantes y menús
  bg_hl = "#1a2234", -- labwc: título activo · línea del cursor
  bg_alt = "#161d2e", -- foot: regular0
  bg_sel = "#25324a", -- labwc: fila activa del menú · fish: selección del pager
  border = "#2a3348", -- labwc: borde inactivo / separador
  border_hl = "#3d4a66", -- labwc: botón inactivo · acero medio

  -- Texto, de más apagado a más brillante
  comment = "#5d6882", -- fish: comentarios
  punct = "#5d6882", -- fish: «end» y autosugerencia
  oper = "#8d99b3", -- fish: operadores y comillas
  bracket = "#9fc7ff", -- holo: enlaces y delimitadores
  prop = "#c6d0e3", -- fuzzel: text
  param = "#c6d0e3", -- fish: parámetros
  type = "#8fd2dd", -- holo: cian suave
  const = "#d4bc8a", -- champán apagado
  fg = "#e8edf7", -- gtk: window_fg · fish: normal
  fg_bright = "#f5f8ff", -- foot: foreground
  sel = "#e8edf7", -- fuzzel: selection (se usa invertido: búsqueda activa, etiquetas de flash)
  white = "#ffffff", -- fish: comandos
}

-- Colores ANSI de foot: se usan tal cual en :terminal, lazygit, etc.
M.ansi = {
  "#161d2e",
  "#c995a8",
  "#9ec9b8",
  "#d4bc8a",
  "#9fc7ff",
  "#b9a8dc",
  "#8fd2dd",
  "#e8edf7",
  "#3d4a66",
  "#e0a9ba",
  "#bce3d4",
  "#f0d9a8",
  "#c2dcff",
  "#d4c5f0",
  "#b8e8f0",
  "#ffffff",
}

-- Estados (diagnósticos y git).
-- «grays» es el modo fiel al dotfile: solo brillo de plata, sin color.
-- «hues» es opcional (vim.g.ink_semantic = true): tonos holo apagados solo para estados.
M.grays = {
  error = "#ffffff",
  warn = "#e8edf7",
  info = "#c6d0e3",
  hint = "#5d6882",
  ok = "#f5f8ff",
  add = "#ffffff",
  change = "#c6d0e3",
  delete = "#5d6882",
  add_bg = "#1a2234",
  change_bg = "#161c2c",
  delete_bg = "#111726",
  text_bg = "#25324a",
}
M.hues = {
  error = "#e0a9ba",
  warn = "#f0d9a8",
  info = "#9fc7ff",
  hint = "#8fd2dd",
  ok = "#9ec9b8",
  add = "#9ec9b8",
  change = "#d4bc8a",
  delete = "#c995a8",
  add_bg = "#142525",
  change_bg = "#25221a",
  delete_bg = "#2a1b24",
  text_bg = "#25324a",
}

return M
