defmodule Claper.PostsTest do
  use Claper.DataCase

  alias Claper.Posts

  import Claper.{PostsFixtures, AccountsFixtures, EventsFixtures}

  alias Claper.Posts.{Post, PostReply}

  describe "posts" do
    @invalid_attrs %{body: "a"}

    test "list_posts/0 returns all posts from an event" do
      post = post_fixture(%{}, [:event])
      assert Posts.list_posts(post.event.uuid, [:event]) == [post]
    end

    test "get_post!/1 returns the post with given id" do
      post = post_fixture(%{}, [:event])
      assert Posts.get_post!(post.uuid, [:event]) == post
    end

    test "create_post/1 with valid data creates a post" do
      user = user_fixture()
      event = event_fixture()
      valid_attrs = %{body: "some body", user_id: user.id, event_id: event.id, name: "some name"}

      assert {:ok, %Post{} = post} = Posts.create_post(event, valid_attrs)
      assert post.body == "some body"
    end

    test "create_post/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Posts.create_post(%{}, @invalid_attrs)
    end

    test "update_post/2 with valid data updates the post" do
      post = post_fixture()
      update_attrs = %{body: "some updated body"}

      assert {:ok, %Post{} = post} = Posts.update_post(post, update_attrs)
      assert post.body == "some updated body"
    end

    test "update_post/2 with invalid data returns error changeset" do
      post = post_fixture(%{}, [:event])
      assert {:error, %Ecto.Changeset{}} = Posts.update_post(post, @invalid_attrs)
      assert post == Posts.get_post!(post.uuid, [:event])
    end

    test "attendee creation accepts only body content and keeps the trusted actor" do
      event = event_fixture()
      presentation = Claper.PresentationsFixtures.presentation_file_fixture(%{event: event})

      Claper.PresentationsFixtures.presentation_state_fixture(%{
        presentation_file: presentation,
        position: 3,
        chat_enabled: true,
        anonymous_chat_enabled: true
      })

      user = user_fixture()
      victim = user_fixture()

      attrs = %{
        body: "An attendee question?",
        user_id: victim.id,
        attendee_identifier: "forged-attendee",
        name: "Forged name",
        position: 100,
        pinned: true,
        like_count: 100,
        love_count: 100,
        lol_count: 100
      }

      assert {:ok, %Post{} = post} =
               Posts.create_attendee_post(event, {:user, user, "Actual name"}, attrs)

      assert post.user_id == user.id
      assert post.attendee_identifier == nil
      assert post.name == "Actual name"
      assert post.position == 3
      refute post.pinned
      assert {post.like_count, post.love_count, post.lol_count} == {0, 0, 0}
    end

    test "trusted post creation and presenter pinning retain moderation fields" do
      event = event_fixture()

      assert {:ok, post} =
               Posts.create_post(event, %{
                 body: "A moderated question?",
                 pinned: true,
                 like_count: 12
               })

      assert post.pinned
      assert post.like_count == 12
      assert {:ok, unpinned} = Posts.toggle_pin_post(post)
      refute unpinned.pinned
      assert {:ok, pinned} = Posts.toggle_pin_post(unpinned)
      assert Posts.get_post!(pinned.uuid).pinned
    end

    test "create_post_reply/4 appends multiple host replies in order" do
      host = user_fixture()
      event = event_fixture(%{user: host})
      post = post_fixture(%{event: event})
      actor = {:user, host, nil}

      assert {:ok, %PostReply{body: "First answer", author_role: :host}} =
               Posts.create_post_reply(event, post.uuid, actor, "First answer")

      assert {:ok, %PostReply{body: "Second answer", author_role: :host}} =
               Posts.create_post_reply(event, post.uuid, actor, "Second answer")

      replied_post = Posts.get_post!(post.uuid, [:replies])
      assert Enum.map(replied_post.replies, & &1.body) == ["First answer", "Second answer"]
    end

    test "create_post_reply/4 lets the anonymous root author reply" do
      event = event_fixture()

      post =
        post_fixture(%{
          event: event,
          user_id: nil,
          attendee_identifier: "attendee-1",
          name: "Ada"
        })

      assert {:ok, %PostReply{} = reply} =
               Posts.create_post_reply(
                 event,
                 post.uuid,
                 {:attendee, "attendee-1", "Ada"},
                 "Follow-up"
               )

      assert reply.author_role == :attendee
      assert reply.author_name == "Ada"
      assert reply.attendee_identifier == "attendee-1"
    end

    test "create_post_reply/4 rejects other attendees" do
      event = event_fixture()
      post = post_fixture(%{event: event, user_id: nil, attendee_identifier: "attendee-1"})

      assert {:error, :forbidden} =
               Posts.create_post_reply(
                 event,
                 post.uuid,
                 {:attendee, "attendee-2", "Grace"},
                 "Not my thread"
               )
    end

    test "create_post_reply/4 returns an error changeset for a blank reply" do
      host = user_fixture()
      event = event_fixture(%{user: host})
      post = post_fixture(%{event: event})

      assert {:error, %Ecto.Changeset{}} =
               Posts.create_post_reply(event, post.uuid, {:user, host, nil}, "   ")
    end

    test "delete_post_reply/3 permits the reply author" do
      event = event_fixture()

      post =
        post_fixture(%{
          event: event,
          user_id: nil,
          attendee_identifier: "attendee-1",
          name: "Ada"
        })

      actor = {:attendee, "attendee-1", "Ada"}
      {:ok, reply} = Posts.create_post_reply(event, post.uuid, actor, "Remove me")

      assert {:ok, %PostReply{}} = Posts.delete_post_reply(event, reply.uuid, actor)
      assert Posts.get_post!(post.uuid, [:replies]).replies == []
    end

    test "facilitators can create and delete replies" do
      owner = user_fixture()
      facilitator = user_fixture()
      event = event_fixture(%{user: owner})
      activity_leader_fixture(%{event: event, user: facilitator})
      post = post_fixture(%{event: event})
      actor = {:user, facilitator, nil}

      assert {:ok, %PostReply{author_role: :host} = reply} =
               Posts.create_post_reply(event, post.uuid, actor, "Facilitator answer")

      assert {:ok, %PostReply{}} = Posts.delete_post_reply(event, reply.uuid, actor)
      assert Posts.get_post!(post.uuid, [:replies]).replies == []
    end

    test "delete_post_reply/3 rejects other attendees and scopes replies to the event" do
      event = event_fixture()
      other_event = event_fixture()

      post =
        post_fixture(%{
          event: event,
          user_id: nil,
          attendee_identifier: "attendee-1"
        })

      {:ok, reply} =
        Posts.create_post_reply(
          event,
          post.uuid,
          {:attendee, "attendee-1", "Ada"},
          "Keep me"
        )

      assert {:error, :forbidden} =
               Posts.delete_post_reply(event, reply.uuid, {:attendee, "attendee-2", "Grace"})

      assert {:error, :not_found} =
               Posts.delete_post_reply(
                 other_event,
                 reply.uuid,
                 {:attendee, "attendee-1", "Ada"}
               )

      assert [%PostReply{uuid: reply_uuid}] = Posts.get_post!(post.uuid, [:replies]).replies
      assert reply_uuid == reply.uuid
    end

    test "delete_post/1 keeps the row and stamps deleted_at" do
      post = post_fixture(%{}, [:event])
      assert {:ok, %Post{} = deleted} = Posts.delete_post(post)
      assert deleted.deleted_at

      assert %Post{deleted_at: %NaiveDateTime{}} = Repo.get!(Post, post.id)
      assert_hidden_from_lists(post)
    end

    test "get_post_for_event/3 returns post when it belongs to the event" do
      event = event_fixture()
      post = post_fixture(%{event: event}, [:event])

      fetched_post = Posts.get_post_for_event(post.uuid, event.id, [:event])
      assert fetched_post.id == post.id
    end

    test "get_post_for_event/3 returns nil when post belongs to a different event" do
      event_a = event_fixture()
      event_b = event_fixture()
      post = post_fixture(%{event: event_a})

      assert is_nil(Posts.get_post_for_event(post.uuid, event_b.id))
    end

    test "get_post_for_event/3 returns nil for nonexistent post uuid" do
      event = event_fixture()
      assert is_nil(Posts.get_post_for_event(Ecto.UUID.generate(), event.id))
    end
  end

  describe "moderation" do
    setup do
      event = event_fixture()
      presentation = Claper.PresentationsFixtures.presentation_file_fixture(%{event: event})

      state =
        Claper.PresentationsFixtures.presentation_state_fixture(%{
          presentation_file: presentation,
          chat_enabled: true,
          anonymous_chat_enabled: true,
          moderation_enabled: true
        })

      Phoenix.PubSub.subscribe(Claper.PubSub, "event:#{event.uuid}")

      %{event: event, state: state}
    end

    test "create_post/2 holds the post and broadcasts it as pending", %{event: event} do
      assert {:ok, post} = Posts.create_post(event, %{body: "Held question?", position: 0})

      refute Repo.get!(Post, post.id).approved
      assert_receive {:post_pending, %Post{id: id}}
      assert id == post.id
      refute_receive {:post_created, _}
    end

    test "a pending post is absent from every list until it is approved", %{event: event} do
      {:ok, post} = Posts.create_post(event, %{body: "Held question?", position: 0})
      {:ok, pinned} = Posts.create_post(event, %{body: "Held pinned?", position: 0, pinned: true})

      assert_hidden_from_lists(post)
      assert_hidden_from_lists(pinned)
      assert Enum.map(Posts.list_pending_posts(event.uuid), & &1.id) == [post.id, pinned.id]

      assert {:ok, approved} = Posts.approve_post(post)
      assert approved.approved
      assert_receive {:post_created, %Post{id: id}}
      assert id == post.id

      assert Enum.map(Posts.list_posts(event.uuid), & &1.id) == [post.id]
      assert Enum.map(Posts.list_questions(event.uuid), & &1.id) == [post.id]
      assert Enum.map(Posts.list_unpinned_posts(event.uuid), & &1.id) == [post.id]
      assert Posts.list_pinned_posts(event.uuid) == []
      assert Enum.map(Posts.list_pending_posts(event.uuid), & &1.id) == [pinned.id]

      assert {:ok, _} = Posts.approve_post(pinned)
      assert Enum.map(Posts.list_pinned_posts(event.uuid), & &1.id) == [pinned.id]
    end

    test "reject_post/1 keeps the row with deleted_at and hides it", %{event: event} do
      {:ok, post} = Posts.create_post(event, %{body: "Rejected question?", position: 0})

      assert {:ok, rejected} = Posts.reject_post(post)
      assert_receive {:post_deleted, %Post{id: id}}
      assert id == post.id
      assert rejected.deleted_at

      stored = Repo.get!(Post, post.id)
      assert stored.deleted_at
      refute stored.approved
      assert_hidden_from_lists(post)
      assert Posts.list_pending_posts(event.uuid) == []

      assert {:error, %Ecto.Changeset{}} = Posts.approve_post(rejected)
      refute_receive {:post_created, _}
      refute Repo.get!(Post, post.id).approved
    end

    test "an approval whose row was deleted underneath does not approve or broadcast", %{
      event: event
    } do
      {:ok, post} = Posts.create_post(event, %{body: "Deleted underneath?", position: 0})
      assert_receive {:post_pending, _}

      {:ok, _} = Posts.delete_post(post)
      assert_receive {:post_deleted, %Post{}}

      assert {:error, _} = Posts.approve_post(post)
      refute_receive {:post_created, _}

      stored = Repo.get!(Post, post.id)
      refute stored.approved
      assert stored.deleted_at
    end

    test "a second approve of an already approved post does not approve or broadcast twice", %{
      event: event
    } do
      {:ok, post} = Posts.create_post(event, %{body: "Approve twice?", position: 0})
      assert_receive {:post_pending, _}

      assert {:ok, _} = Posts.approve_post(post)
      assert_receive {:post_created, _}

      assert {:error, _} = Posts.approve_post(post)
      refute_receive {:post_created, _}
    end

    test "get_post_for_event/3 returns nil for a soft-deleted post", %{event: event} do
      {:ok, post} = Posts.create_post(event, %{body: "Find me deleted?", position: 0})
      assert_receive {:post_pending, _}
      assert %Post{} = Posts.get_post_for_event(post.uuid, event.id)

      {:ok, _} = Posts.delete_post(post)
      assert_receive {:post_deleted, _}

      assert is_nil(Posts.get_post_for_event(post.uuid, event.id))
    end

    test "a second delete of an already deleted post is a no-op", %{event: event} do
      {:ok, post} = Posts.create_post(event, %{body: "Delete twice?", position: 0})
      assert_receive {:post_pending, _}

      assert {:ok, first} = Posts.delete_post(post)
      assert_receive {:post_deleted, %Post{id: id}}
      assert id == post.id
      refute is_nil(first.deleted_at)

      # `post` is the stale struct a caller loaded before this delete.
      assert {:ok, second} = Posts.delete_post(post)
      assert second.deleted_at == first.deleted_at
      refute_receive {:post_deleted, _}
      assert Repo.get!(Post, post.id).deleted_at == first.deleted_at
    end

    test "moderator delete of an approved post keeps the row and hides it", %{
      event: event,
      state: state
    } do
      {:ok, _} =
        Claper.Presentations.update_presentation_state(state, %{moderation_enabled: false})

      {:ok, post} = Posts.create_post(event, %{body: "Published?", position: 0, pinned: true})
      assert_receive {:post_created, _}
      assert [_] = Posts.list_posts(event.uuid)

      assert {:ok, _} = Posts.delete_post(post)

      assert Repo.get!(Post, post.id).deleted_at
      assert_hidden_from_lists(post)
    end

    test "attendee posts cannot forge approval while moderation is on", %{event: event} do
      user = user_fixture()

      assert {:ok, post} =
               Posts.create_attendee_post(event, {:user, user, "Name"}, %{
                 "body" => "Let me through?",
                 "approved" => "true",
                 "deleted_at" => nil
               })

      refute Repo.get!(Post, post.id).approved
      assert_receive {:post_pending, _}
      refute_receive {:post_created, _}
      assert_hidden_from_lists(post)
    end

    test "attendee posts publish immediately when moderation is off", %{
      event: event,
      state: state
    } do
      {:ok, _} =
        Claper.Presentations.update_presentation_state(state, %{moderation_enabled: false})

      assert {:ok, post} =
               Posts.create_attendee_post(event, {:attendee, "attendee-1", nil}, %{
                 "body" => "Straight through"
               })

      assert Repo.get!(Post, post.id).approved
      assert_receive {:post_created, _}
      assert [_] = Posts.list_posts(event.uuid)
    end

    test "the event host skips moderation" do
      host = user_fixture()
      event = moderated_event_fixture(%{user: host})

      assert {:ok, post} =
               Posts.create_attendee_post(event, {:user, host, "Host"}, %{"body" => "Welcome"})

      assert_published(event, post)
    end

    test "a facilitator of the event skips moderation", %{event: event} do
      facilitator = user_fixture()
      activity_leader_fixture(%{event: event, user: facilitator})

      assert {:ok, post} =
               Posts.create_attendee_post(event, {:user, facilitator, "Facilitator"}, %{
                 "body" => "Next slide"
               })

      assert_published(event, post)
    end

    test "a facilitator of another event is held", %{event: event} do
      facilitator = user_fixture()
      other_event = event_fixture()
      activity_leader_fixture(%{event: other_event, user: facilitator})

      assert {:ok, post} =
               Posts.create_attendee_post(event, {:user, facilitator, "Elsewhere"}, %{
                 "body" => "Wrong event?"
               })

      refute Repo.get!(Post, post.id).approved
      assert_receive {:post_pending, _}
      refute_receive {:post_created, _}
      assert_hidden_from_lists(post)
      assert Enum.map(Posts.list_pending_posts(event.uuid), & &1.id) == [post.id]
    end

    test "a signed-in participant not leading the event is held", %{event: event} do
      participant = user_fixture()

      assert {:ok, post} =
               Posts.create_attendee_post(event, {:user, participant, "Participant"}, %{
                 "body" => "Held question?"
               })

      refute Repo.get!(Post, post.id).approved
      assert_receive {:post_pending, _}
      refute_receive {:post_created, _}
      assert_hidden_from_lists(post)
      assert Enum.map(Posts.list_pending_posts(event.uuid), & &1.id) == [post.id]
    end
  end

  defp moderated_event_fixture(attrs) do
    event = event_fixture(attrs)
    presentation = Claper.PresentationsFixtures.presentation_file_fixture(%{event: event})

    Claper.PresentationsFixtures.presentation_state_fixture(%{
      presentation_file: presentation,
      chat_enabled: true,
      moderation_enabled: true
    })

    Phoenix.PubSub.subscribe(Claper.PubSub, "event:#{event.uuid}")
    event
  end

  defp assert_published(event, %Post{} = post) do
    assert Repo.get!(Post, post.id).approved
    assert_receive {:post_created, %Post{id: id}}
    assert id == post.id
    refute_receive {:post_pending, _}
    assert Enum.map(Posts.list_posts(event.uuid), & &1.id) == [post.id]
    assert Posts.list_pending_posts(event.uuid) == []
  end

  defp assert_hidden_from_lists(%Post{} = post) do
    event = Repo.preload(post, :event, force: true).event

    for posts <- [
          Posts.list_posts(event.uuid),
          Posts.list_questions(event.uuid),
          Posts.list_pinned_posts(event.uuid),
          Posts.list_unpinned_posts(event.uuid)
        ] do
      refute Enum.any?(posts, &(&1.id == post.id))
    end
  end

  describe "reactions" do
    alias Claper.Posts.Reaction

    import Claper.PostsFixtures

    @invalid_attrs %{icon: nil, post: nil}

    test "reacted_posts/3 from a post for a given user" do
      post = post_fixture()
      reaction = reaction_fixture(%{post: post, user_id: post.user_id})

      assert Posts.reacted_posts(post.event_id, post.user_id, reaction.icon) == [post.id]
    end

    test "create_reaction/1 with valid data creates a reaction" do
      post = post_fixture()
      valid_attrs = %{icon: "some icon", post: post, user_id: post.user_id}

      assert {:ok, %Reaction{} = reaction} = Posts.create_reaction(valid_attrs)
      assert reaction.icon == "some icon"
    end

    test "create_reaction/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Posts.create_reaction(@invalid_attrs)
    end

    test "delete_reaction/1 deletes the reaction" do
      post = post_fixture()
      reaction = reaction_fixture(%{post: post, user_id: post.user_id})

      assert {:ok, %Post{}} =
               Posts.delete_reaction(%{user_id: post.user_id, post: post, icon: "some icon"})

      assert_raise Ecto.NoResultsError, fn -> Posts.get_reaction!(reaction.id) end
    end
  end
end
