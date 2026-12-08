{
  config,
  mainaddr,
  lib,
  ...
}:
let
  subdomain = "ai";
in
{
  services = {
    open-webui = {
      enable = true;
      port = 43124;
      environmentFile = config.sops.secrets.open-webui-env.path;
      environment = {
        OLLAMA_API_BASE_URL = "http://127.0.0.1:${toString config.services.ollama.port}";
        OPENAI_API_BASE_URL = "http://oracle.localdomain:8012/v1";
        ENABLE_OPENAI_API = "True";
        USER_PERMISSIONS_FEATURES_AUTOMATIONS = "True";

        # rag and voice on oracle too, cpu side so chats keep the gpu. the keys are
        # in open-webui-env.age (*_API_KEY = the llama key)
        RAG_EMBEDDING_ENGINE = "openai";
        RAG_OPENAI_API_BASE_URL = "http://oracle.localdomain:8013/v1";
        RAG_EMBEDDING_MODEL = "embed";
        # embeddinggemma's own prompts, it separates much better with them
        RAG_EMBEDDING_QUERY_PREFIX = "task: search result | query: ";
        RAG_EMBEDDING_CONTENT_PREFIX = "title: none | text: ";
        RAG_EMBEDDING_BATCH_SIZE = "8";
        RAG_RERANKING_ENGINE = "external";
        RAG_EXTERNAL_RERANKER_URL = "http://oracle.localdomain:8013/v1/rerank";
        RAG_RERANKING_MODEL = "rerank";
        ENABLE_RAG_HYBRID_SEARCH = "True";
        AUDIO_STT_ENGINE = "openai";
        AUDIO_STT_OPENAI_API_BASE_URL = "http://oracle.localdomain:8014/v1";
        AUDIO_STT_MODEL = "whisper";
        AUDIO_TTS_ENGINE = "openai";
        AUDIO_TTS_OPENAI_API_BASE_URL = "http://oracle.localdomain:8014/v1";
        AUDIO_TTS_MODEL = "piper";
        AUDIO_TTS_VOICE = "lessac";
        WEBUI_URL = "https://${subdomain}.${mainaddr}/";
        SCARF_NO_ANALYTICS = "True";
        DO_NOT_TRACK = "True";
        ANONYMIZED_TELEMETRY = "False";

        ENABLE_COMMUNITY_SHARING = "False";
        ENABLE_ADMIN_EXPORT = "False";

        ENABLE_OLLAMA_API = if config.services.ollama.enable then "True" else "False";
        ENABLE_OAUTH_SIGNUP = "True";
        ENABLE_PERSISTENT_CONFIG = "False";
        ENABLE_OAUTH_PERSISTENT_CONFIG = "False";
        WEBUI_AUTH = "True";
        ENABLE_SIGNUP = "True";
        DEFAULT_USER_ROLE = "user";
        WEBUI_AUTH_TRUSTED_EMAIL_HEADER = "Remote-Email";
        WEBUI_AUTH_TRUSTED_NAME_HEADER = "Remote-User";
        WEBUI_AUTH_TRUSTED_GROUPS_HEADER = "Remote-Groups";
        WEBUI_SESSION_COOKIE_SECURE = "True";
        WEBUI_AUTH_COOKIE_SECURE = "True";
        OAUTH_ADMIN_ROLES = "aiadmin";
        ENABLE_OAUTH_GROUP_MANAGEMENT = "true";
        ENABLE_OAUTH_GROUP_CREATION = "true";
        ENABLE_OAUTH_ROLE_MANAGEMENT = "true";
      };
    };
    traefik.dynamicConfigOptions.http = {
      routers.open-webui = {
        rule = "Host(`${subdomain}.${mainaddr}`)";
        service = "open-webui";
        entryPoints = [
          "http"
          "https"
        ];
        middlewares = [ "tinyauth@docker" ];
        tls = { };
      };
      services.open-webui.loadBalancer.servers = [
        {
          url = "http://localhost:${toString config.services.open-webui.port}/";
        }
      ];
    };
  };
  virtualisation.quadlet.containers.tinyauth.containerConfig.labels."tinyauth.apps.${subdomain}.oauth.groups" =
    lib.mkIf (config.virtualisation.quadlet.containers ? tinyauth) "admin,main";
}
