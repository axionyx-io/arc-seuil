// Router de test (lot du 11/12, item 4) : un écran de navigation monté seul (useRouter, RouterLink,
// onBeforeRouteLeave/Update) trouve un router et une route active, sans « [Vue warn]: injection "Symbol(router)" not
// found », « Failed to resolve component: RouterLink » ni « [Vue Router warn]: No active route record ». Historique en
// mémoire : rien ne touche l'URL de jsdom ; une route attrape-tout accepte toute navigation.
import { computed, type Plugin } from "vue";
import { createMemoryHistory, createRouter, matchedRouteKey, type Router } from "vue-router";

// Route active fournie comme RouterView la fournit à l'écran qu'il rend (profondeur 0) : les gardes de sortie et de
// mise à jour de l'écran s'y inscrivent et s'en retirent au démontage, comme dans l'application.
export function activeRoutePlugin(router: Router): Plugin {
  return {
    install(app) {
      app.provide(
        matchedRouteKey,
        computed(() => router.currentRoute.value.matched[0] ?? router.getRoutes()[0]),
      );
    },
  };
}

export function testRouter(): Plugin {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/:rest(.*)*", component: { render: () => null } }],
  });
  return {
    install(app) {
      app.use(router);
      app.use(activeRoutePlugin(router));
    },
  };
}
