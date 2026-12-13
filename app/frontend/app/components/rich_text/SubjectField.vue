<script setup lang="ts">
// Objet d'un e-mail (G10) : une ligne, les données de l'e-mail en pastilles par le menu « Données » (comme le corps),
// jamais d'accolades à taper. Entrée = rien (une seule ligne), collage en texte simple, 150 caractères au plus.
import { computed, onBeforeUnmount, ref, watch } from "vue";
import { useI18n } from "vue-i18n";
import { Extension, Node } from "@tiptap/core";
import StarterKit from "@tiptap/starter-kit";
import { EditorContent, useEditor } from "@tiptap/vue-3";
import { Variable } from "@/lib/rich_text/extensions";
import { docToSubject, subjectToDoc } from "@/lib/rich_text/subject";
import { variableSample } from "@/lib/rich_text/schema";

const props = withDefaults(
  defineProps<{
    modelValue: string;
    variables: readonly string[];
    label: string;
    id: string;
    placeholder?: string;
    max?: number;
    // Refus du serveur pour l'objet (lot après livraison 09/12, comme le corps) : aria-invalid et aria-describedby vers
    // le message posé au-dessus du champ.
    invalid?: boolean;
    describedBy?: string | null;
  }>(),
  { placeholder: "", max: 150, invalid: false, describedBy: null },
);
function ariaRefusal(): Record<string, string> {
  return props.invalid && props.describedBy
    ? { "aria-invalid": "true", "aria-describedby": props.describedBy }
    : {};
}
const emit = defineEmits<{ (e: "update:modelValue", value: string): void }>();
const { t } = useI18n();
const menu = ref(false);

const OneLine = Node.create({ name: "doc", topNode: true, content: "paragraph" });
const SingleLine = Extension.create({
  name: "seuilSingleLine",
  addKeyboardShortcuts: () => ({ Enter: () => true, "Shift-Enter": () => true, "Mod-Enter": () => true }),
});
const variableLabel = (key: string) => t(`app.rich_text.variables.${key.replace(".", "_")}`);

const editor = useEditor({
  injectCSS: false, // CSP sans style en ligne : styles dans rich_text_editor.css
  content: subjectToDoc(props.modelValue, props.variables),
  extensions: [
    StarterKit.configure({
      document: false,
      blockquote: false,
      bold: false,
      bulletList: false,
      code: false,
      codeBlock: false,
      hardBreak: false,
      heading: false,
      horizontalRule: false,
      italic: false,
      link: false,
      listItem: false,
      listKeymap: false,
      orderedList: false,
      strike: false,
      underline: false,
      trailingNode: false,
      dropcursor: false,
      gapcursor: false,
    }),
    OneLine,
    SingleLine,
    Variable.configure({ label: variableLabel }),
  ],
  editorProps: {
    attributes: {
      id: props.id,
      class: "subject-field-input",
      role: "textbox",
      "aria-multiline": "false",
      "aria-label": props.label,
      "data-placeholder": props.placeholder,
      ...ariaRefusal(),
    },
    // Collage : texte simple sur une ligne.
    transformPastedHTML: (html) => html.replace(/<[^>]*>/g, " "),
    transformPastedText: (text) => text.replace(/\s+/g, " "),
  },
  onUpdate: ({ editor: e }) => {
    const value = docToSubject(e.getJSON());
    if (value.length > props.max) {
      e.commands.undo();
      return;
    }
    emit("update:modelValue", value);
  },
});
onBeforeUnmount(() => editor.value?.destroy());
// Refus posé ou levé après le montage : attributs de la surface d'édition mis à jour (comme RichTextEditor).
watch(
  () => [props.invalid, props.describedBy],
  () => {
    const e = editor.value;
    if (!e) return;
    const attributes = { ...(e.options.editorProps.attributes as Record<string, string>) };
    delete attributes["aria-invalid"];
    delete attributes["aria-describedby"];
    e.setOptions({
      editorProps: { ...e.options.editorProps, attributes: { ...attributes, ...ariaRefusal() } },
    });
  },
);

const length = computed(() => props.modelValue.length);
function insert(key: string) {
  editor.value?.chain().focus().insertVariable(key).run();
  menu.value = false;
}
function onKey(event: KeyboardEvent) {
  if (event.key === "Escape" && menu.value) {
    menu.value = false;
    event.stopPropagation();
  }
}
</script>

<template>
  <div class="subject-field" @keydown="onKey">
    <EditorContent :editor="editor" class="subject-field-box" />
    <span v-if="variables.length" class="rt-menu-anchor">
      <button
        type="button"
        class="button button--small button--ghost"
        :aria-expanded="menu"
        :aria-controls="`${id}-data`"
        @click="menu = !menu"
      >
        {{ t("app.rich_text.data") }} ▾
      </button>
      <ul
        v-if="menu"
        :id="`${id}-data`"
        class="rt-popover rt-menu"
        role="menu"
        :aria-label="t('app.rich_text.data')"
      >
        <li v-for="key in variables" :key="key" role="none">
          <button type="button" role="menuitem" @click="insert(key)">
            {{ variableLabel(key) }}
            <small>{{ variableSample(key) }}</small>
          </button>
        </li>
      </ul>
    </span>
    <small class="muted subject-field-count">{{ length }} / {{ max }}</small>
  </div>
</template>
