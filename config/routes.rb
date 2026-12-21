Rails.application.routes.draw do
  resource :session
  # The authenticator-code step of signing in, when MFA_ENABLED (User::Mfa).
  resource :session_mfa, path: "session/mfa", only: %i[ new create ]
  # The reset form works from a token held in the session, not one in the path:
  # see PasswordsController#edit.
  get "/passwords/reset", to: "passwords#reset_form", as: :reset_password
  patch "/passwords/reset", to: "passwords#reset"
  post "/passwords/reset", to: "passwords#claim", as: :claim_password_reset
  resources :passwords, param: :token, only: %i[ new create edit ]
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  # Defines the root path route ("/")
  # root "posts#index"

  get 'password_resets/new'

  get 'password_resets/edit'


  # Record from the microphone and save the file locally. Entirely
  # browser-side: nothing is uploaded and there is no endpoint behind it.
  get '/audio_recorder', to: 'audio_recorder#show', as: :audio_recorder

  get '/documentation',       to: 'documentation#index', as: :documentation_index
  get '/documentation/:slug', to: 'documentation#show',  as: :documentation_show, constraints: { slug: /[A-Za-z0-9_\-]+/ }

  get :echo, to: 'pages#echo'

  root 'pages#home'
    # get '/login', to: 'sessions#new'
  # post '/login', to: 'sessions#create'
  # get '/confirmation', to: 'sessions#confirmation'
  # post '/confirm', to: 'sessions#confirm'
  # delete '/logout', to: 'sessions#destroy'
  # get '/logout2', to: 'sessions#destroy2'

  # No signup: accounts come by invitation (AccessLinksController).
  resources :users, except: %i[ new create ] do
    collection do
      get :unactivated
      get :active
    end
    member do
      patch :activate
      patch :deactivate
    end
  end
  # resources :sessions, only: [:create]
  resources :password_resets,     only: [:new, :create, :edit, :update]


  resources :annotations

  get 'projects/:id/research_team', :to => 'projects#research_team', :as => 'projects_research_team'
  get 'projects/:id/users_not_in_project', to: 'projects#users_not_in_project', :as => 'users_not_in_project'
  get 'groups/:id/users_not_in', to: 'groups#users_not_in', :as => 'users_not_in'
  get 'projects/:id/project_users', to: 'projects#project_users', :as => 'project_project_users'
  get 'tasks/:id/task_users', to: 'tasks#task_users', :as => 'task_task_users'
  get 'tasks/:id/users_not_in_task', to: 'tasks#users_not_in_task', :as => 'users_not_in_task'
  get 'tasks/recreate', :to => 'tasks#recreate'



  resources :node_classes
  resources :nodes
  resources :trees
  resources :node_values
  resources :nde_values
  resources :constants
  resources :tasks, :except => [:new, :create]#if the task already exists, we can infer the project, for new/create it must be specified
  resources :projects, except: [ :new, :edit ] do
    resources :tasks, except: [ :new, :edit, :index ] do
      member do
        # A drawing of everything this task's kits have annotated: the graph
        # tables, snapshotted from the log and laid out on a timeline.
        get :graph
        post :kit_generation_preview
        post :generate_kits
        post :process_kits
        post :process_kits_preview
        get :kit_processor
        patch :reassign_many_kits
      end
    end
  end
  # Add every member of another task to this one, and the tasks that offers.
  get "/task_users/source_tasks", to: 'task_users#source_tasks'
  post "/task_users/copy_from_task", to: 'task_users#copy_from_task'
  resources :task_users, :only => [ :show, :create, :update, :destroy ]
  resources :project_users
  post "/project_users/invite", to: "project_users#invite", as: "project_users_invite"
  post "/users/invite", to: "users#invite", as: "users_invite"
  # The list of documents a task gives to every one of its users, which the
  # SameListForEveryone workflow reads. Entered on the Task tab.
  get "/task_docids", to: 'task_docids#index'
  post "/task_docids", to: 'task_docids#replace'
  get "/kits/all", to: 'kits#all'
  # Rebuilds the kit's annotation-graph projection (graph_nodes / graph_arcs)
  # and returns it — the waveform's Graph button.
  post "/kits/graph", to: 'kits#graph'
  # The same payload the tool loads with, rebuilt from the graph tables — a
  # cross-check, so it reads what the last snapshot wrote rather than rebuilding.
  get "/kits/graph_payload", to: 'kits#graph_payload'
  # The imported graph covering this kit's audio, if one was imported for it —
  # what the transcribe_text_only mode transcribes against.
  post "/kits/imported", to: 'kits#imported'
  post "/create_kits_from_kits_tab", to: 'kits#create_kits_from_kits_tab'
  resource :kits do
    member do
      post ':id/unlock_tree', action: :unlock_tree, as: :unlock_tree
      get :get
      patch :change_kit_state
      post :get_time_spent
      get :get_time_spent
      post :change_time_spent
      post :get_message_from_journal
      get ':id/show', :action => :show, :as => :show
      patch ':id/update', :action => :update, :as => :update
      get 'task/:id', :action => :task, :as => :task
      post :set_kits_done
      patch 'fix_floating_kits/:task/:new_state', :action => :fix_floating_kits, :as => :fix_floating_kits
      get :management
      get ':id/undo', action: :undo
    end
  end

  resources :workflows do
    member do
      get 'read_only/:kit_id', to: 'task_users#read_only'
      # get 'quality_control/:kit_id/:task_id', :action => 'quality_control'
      get 'work/:workflow_id', to: 'task_users#get'
      post 'work/:workflow_id/local_audio', to: 'task_users#local_audio'
      # get 'work/:task_user_id/:value', :action => 'work'
      get 'set/:task_user_id/:value', :action => 'set'
      # get 'set_lock/:state', :action => 'set_lock'
    end
  end
  resources :kit_types do
    get 'autocomplete', :on => :collection
  end

  resource :sources do
    member do
      get :text
      get :audio
      get :audio_full
      post :get_text
      post :get_ner
      post :uget
      get :ugett
      post :uget_public
      get :get_download
      get :new
    end
  end

  resources :groups, except: [ :new, :edit ]
  resources :group_users, :only => [:create, :destroy]


  resources :invites
  # Signed-in password change (the dashboard's Account tab).
  get '/account/password/edit', to: 'account_passwords#edit', as: :edit_account_password
  # The security audit log, for system admins (SecurityEventsController).
  resources :security_events, only: :index
  # Two-step sign-in setup and recovery codes (MFA_ENABLED; AccountMfasController).
  get '/account/mfa', to: 'account_mfas#show', as: :account_mfa
  post '/account/mfa', to: 'account_mfas#create'
  post '/account/mfa/recovery_codes', to: 'account_mfas#recovery_codes', as: :account_mfa_recovery_codes
  patch '/account/password', to: 'account_passwords#update', as: :account_password
  # One-time sign-in links: index/create are the admin side (JSON), and
  # /access/:id/:token is the link a new user clicks.
  resources :access_links, only: [ :index, :create ]
  # Named revoke_ rather than taken from the resource: `resources ... :destroy`
  # would claim the name `access_link`, which the claim page below already has.
  # The name says what it does, which is better anyway.
  delete '/access_links/:id', to: 'access_links#destroy', as: :revoke_access_link,
         constraints: { id: /\d+/ }
  # A one-time sign-in link is /access/:id#<token>. The token is in the
  # fragment, which a browser never sends, so opening the page has no effect —
  # whatever fetches a link in an email or a chat message (a preview bot, a
  # URL-defence proxy, a mail scanner) cannot spend it. The page's script posts
  # the token to #claim, and that is the only thing that activates the account,
  # spends the link and makes a session. Same shape as the reset link;
  # see PasswordsController#claim.
  get  '/access/:id',   to: 'access_links#show',  as: :access_link,
       constraints: { id: /\d+/ }
  post '/access/claim', to: 'access_links#claim', as: :claim_access_link
  # Links minted before 2026-12-18 carry the token in the path. Honoured, and
  # also without a side effect: the page fills the field in instead of reading
  # a fragment. Delete this once none can still be inside its seven days.
  get  '/access/:id/:token', to: 'access_links#show', as: :legacy_access_link,
       constraints: { id: /\d+/, token: /[A-Za-z0-9_\-]+/ }
  resources :features, except: [ :new, :edit ]

  post '/token', to: 'cognito_token#get_credentials'
  # Per-project S3 credentials, the parallel path to /token — see
  # aws/s3_project_prefixes.md. Off unless S3_BUCKET and S3_ROLE_ARN are set.
  post '/s3_session', to: 's3_sessions#create'
    
  resources :actions, only: [ :create ]
  resources :xamespaces, except: [ :new, :edit ]

  # Disabled 2026-11-05, not deleted — `JwtsController` and its nine tests stay
  # for when this is picked up again. It mints bearer tokens for API clients
  # that don't exist yet: `POST /jwts` checked an email and password without
  # authentication, and `GET /jwts` handed back Cognito credentials. Nothing in
  # this app's own interface calls either, and without a `jwt_secret` in
  # credentials `JWT.encode` was raising, so the route answered 500 to a
  # correct password. Uncomment to bring it back; the rack-attack throttle on
  # /jwts is still in place and waiting for it.
  # resources :jwts, only: [ :create, :index ]

end
