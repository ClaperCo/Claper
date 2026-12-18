defmodule Claper.QuizzesTest do
  use Claper.DataCase

  alias Claper.Quizzes
  alias Claper.Quizzes.Quiz

  import Claper.QuizzesFixtures
  import Claper.PresentationsFixtures
  import Claper.AccountsFixtures

  describe "quizzes" do
    test "list_quizzes/1 returns all quizzes for a presentation file" do
      presentation_file = presentation_file_fixture()
      quiz = quiz_fixture(%{presentation_file: presentation_file})
      assert Quizzes.list_quizzes(presentation_file.id) == [quiz]
    end

    test "list_quizzes_at_position/2 returns quizzes at specific position" do
      presentation_file = presentation_file_fixture()
      quiz = quiz_fixture(%{presentation_file: presentation_file, position: 1})

      assert Quizzes.list_quizzes_at_position(presentation_file.id, 1) == [quiz]
      assert Quizzes.list_quizzes_at_position(presentation_file.id, 2) == []
    end

    test "get_quiz!/1 returns the quiz with given id" do
      quiz = quiz_fixture()
      fetched_quiz = Quizzes.get_quiz!(quiz.id, quiz_questions: :quiz_question_opts)

      # Compare all fields except the virtual percentage field in quiz_question_opts
      assert Map.drop(fetched_quiz, [:quiz_questions]) == Map.drop(quiz, [:quiz_questions])
      assert length(fetched_quiz.quiz_questions) == length(quiz.quiz_questions)

      Enum.zip(fetched_quiz.quiz_questions, quiz.quiz_questions)
      |> Enum.each(fn {fetched_question, original_question} ->
        assert Map.drop(fetched_question, [:quiz_question_opts]) ==
                 Map.drop(original_question, [:quiz_question_opts])

        assert length(fetched_question.quiz_question_opts) ==
                 length(original_question.quiz_question_opts)

        Enum.zip(fetched_question.quiz_question_opts, original_question.quiz_question_opts)
        |> Enum.each(fn {fetched_opt, original_opt} ->
          assert Map.drop(fetched_opt, [:percentage]) == Map.drop(original_opt, [:percentage])
        end)
      end)
    end

    test "create_quiz/1 with valid data creates a quiz" do
      presentation_file = presentation_file_fixture()

      valid_attrs = %{
        title: "Test Quiz",
        position: 1,
        presentation_file_id: presentation_file.id,
        quiz_questions: [
          %{
            content: "Test Question",
            type: "qcm",
            quiz_question_opts: [
              %{content: "Option 1", is_correct: true},
              %{content: "Option 2", is_correct: false}
            ]
          }
        ]
      }

      assert {:ok, %Quiz{} = quiz} = Quizzes.create_quiz(valid_attrs)
      assert quiz.title == "Test Quiz"
      assert quiz.position == 1
      assert length(quiz.quiz_questions) == 1
      assert length(List.first(quiz.quiz_questions).quiz_question_opts) == 2
    end

    test "create_quiz/1 defaults allow_anonymous to true" do
      assert %Quiz{}.allow_anonymous == true

      presentation_file = presentation_file_fixture()

      valid_attrs = %{
        title: "Anonymous Quiz",
        position: 1,
        presentation_file_id: presentation_file.id,
        quiz_questions: [
          %{
            content: "Test Question",
            type: "qcm",
            quiz_question_opts: [
              %{content: "Option 1", is_correct: true},
              %{content: "Option 2", is_correct: false}
            ]
          }
        ]
      }

      assert {:ok, %Quiz{} = quiz} = Quizzes.create_quiz(valid_attrs)
      assert quiz.allow_anonymous == true
      assert Quizzes.get_quiz!(quiz.id).allow_anonymous == true
    end

    test "create_quiz/1 persists explicit allow_anonymous false" do
      presentation_file = presentation_file_fixture()

      attrs = %{
        title: "Sign-in Quiz",
        position: 1,
        allow_anonymous: false,
        presentation_file_id: presentation_file.id,
        quiz_questions: [
          %{
            content: "Test Question",
            type: "qcm",
            quiz_question_opts: [
              %{content: "Option 1", is_correct: true},
              %{content: "Option 2", is_correct: false}
            ]
          }
        ]
      }

      assert {:ok, %Quiz{} = quiz} = Quizzes.create_quiz(attrs)
      assert quiz.allow_anonymous == false
      assert Quizzes.get_quiz!(quiz.id).allow_anonymous == false
    end

    test "create_quiz/1 with invalid data returns error changeset" do
      assert {:error, %Ecto.Changeset{}} = Quizzes.create_quiz(%{})
    end

    test "update_quiz/3 with valid data updates the quiz" do
      quiz = quiz_fixture()
      event_uuid = Ecto.UUID.generate()
      update_attrs = %{title: "Updated Title"}

      assert {:ok, %Quiz{} = updated_quiz} =
               Quizzes.update_quiz(event_uuid, quiz, update_attrs)

      assert updated_quiz.title == "Updated Title"
    end

    test "update_quiz/3 ignores ownership and LTI fields from form params" do
      quiz = quiz_fixture()
      other_presentation_file = presentation_file_fixture()

      assert {:ok, %Quiz{} = updated_quiz} =
               Quizzes.update_quiz(Ecto.UUID.generate(), quiz, %{
                 "title" => "Renamed",
                 "presentation_file_id" => other_presentation_file.id,
                 "lti_resource_id" => -1,
                 "lti_line_item_url" => "https://attacker.example/lineitem"
               })

      assert updated_quiz.title == "Renamed"
      assert updated_quiz.presentation_file_id == quiz.presentation_file_id
      assert updated_quiz.lti_resource_id == nil
      assert updated_quiz.lti_line_item_url == nil
    end

    test "delete_quiz/2 deletes the quiz" do
      quiz = quiz_fixture()
      event_uuid = Ecto.UUID.generate()
      assert {:ok, %Quiz{}} = Quizzes.delete_quiz(event_uuid, quiz)
      assert_raise Ecto.NoResultsError, fn -> Quizzes.get_quiz!(quiz.id) end
    end

    test "change_quiz/2 returns a quiz changeset" do
      quiz = quiz_fixture()
      assert %Ecto.Changeset{} = Quizzes.change_quiz(quiz)
    end

    test "add_quiz_question/1 adds a new question with default options" do
      quiz = quiz_fixture()
      changeset = Quizzes.change_quiz(quiz)
      updated_changeset = Quizzes.add_quiz_question(changeset)

      questions = Ecto.Changeset.get_field(updated_changeset, :quiz_questions)
      # Original + new question
      assert length(questions) == 2

      new_question = List.last(questions)
      # Two default options
      assert length(new_question.quiz_question_opts) == 2
    end

    test "submit_quiz/4 with user records responses and updates counts" do
      quiz = quiz_fixture(%{enabled: true})
      user = user_fixture()
      event_uuid = Ecto.UUID.generate()
      question = List.first(quiz.quiz_questions)
      option = List.first(question.quiz_question_opts)

      assert {:ok, updated_quiz} =
               Quizzes.submit_quiz(user, event_uuid, [option], quiz.id)

      updated_option =
        updated_quiz.quiz_questions
        |> List.first()
        |> Map.get(:quiz_question_opts)
        |> List.first()

      assert updated_option.response_count == 1
    end

    test "submit_quiz/4 with attendee_identifier records responses" do
      quiz = quiz_fixture(%{enabled: true})
      event_uuid = Ecto.UUID.generate()
      question = List.first(quiz.quiz_questions)
      option = List.first(question.quiz_question_opts)
      attendee_id = "test-attendee"

      assert {:ok, _updated_quiz} =
               Quizzes.submit_quiz(attendee_id, event_uuid, [option], quiz.id)

      responses = Quizzes.get_quiz_responses(attendee_id, quiz.id)
      assert length(responses) == 1
    end

    test "calculate_user_score/2 correctly calculates score" do
      quiz = quiz_fixture(%{enabled: true})
      user = user_fixture()
      question = List.first(quiz.quiz_questions)
      correct_option = Enum.find(question.quiz_question_opts, & &1.is_correct)

      # Submit correct answer
      {:ok, _} = Quizzes.submit_quiz(user, Ecto.UUID.generate(), [correct_option], quiz.id)
      assert {1, 1} = Quizzes.calculate_user_score(user.id, quiz.id)
    end

    test "disable_all/2 disables all quizzes at position" do
      presentation_file = presentation_file_fixture()
      quiz = quiz_fixture(%{presentation_file: presentation_file, position: 1, enabled: true})

      Quizzes.disable_all(presentation_file.id, 1)
      updated_quiz = Quizzes.get_quiz!(quiz.id)
      refute updated_quiz.enabled
    end

    test "set_enabled/1 enables a quiz" do
      quiz = quiz_fixture(%{enabled: false})
      assert {:ok, updated_quiz} = Quizzes.set_enabled(quiz.id)
      assert updated_quiz.enabled
    end

    test "set_disabled/1 disables a quiz" do
      quiz = quiz_fixture(%{enabled: true})
      assert {:ok, updated_quiz} = Quizzes.set_disabled(quiz.id)
      refute updated_quiz.enabled
    end

    test "submit_quiz/4 with duplicate opts deduplicates by id" do
      quiz = quiz_fixture(%{enabled: true})
      event_uuid = Ecto.UUID.generate()
      question = List.first(quiz.quiz_questions)
      option = List.first(question.quiz_question_opts)
      attendee_id = "test-attendee-dedup"

      # Simulate the bug: same opt appears twice (e.g. due to stale struct comparison)
      duplicate_opts = [option, %{option | response_count: option.response_count + 1}]

      assert {:ok, _updated_quiz} =
               Quizzes.submit_quiz(attendee_id, event_uuid, duplicate_opts, quiz.id)

      # Should only create one response despite duplicate opts
      responses = Quizzes.get_quiz_responses(attendee_id, quiz.id)
      assert length(responses) == 1
    end

    test "get_quiz_for_event/3 returns quiz when it belongs to the event" do
      presentation_file = presentation_file_fixture()
      quiz = quiz_fixture(%{presentation_file: presentation_file})

      fetched_quiz = Quizzes.get_quiz_for_event(quiz.id, presentation_file.event_id)
      assert fetched_quiz.id == quiz.id
    end

    test "get_quiz_for_event/3 returns nil when quiz belongs to a different event" do
      presentation_file_a = presentation_file_fixture()
      presentation_file_b = presentation_file_fixture()
      quiz = quiz_fixture(%{presentation_file: presentation_file_a})

      assert is_nil(Quizzes.get_quiz_for_event(quiz.id, presentation_file_b.event_id))
    end

    test "get_quiz_for_event/3 returns nil for nonexistent quiz id" do
      presentation_file = presentation_file_fixture()
      assert is_nil(Quizzes.get_quiz_for_event(-1, presentation_file.event_id))
    end

    test "submit_quiz/4 with user and duplicate opts deduplicates by id" do
      quiz = quiz_fixture(%{enabled: true})
      user = user_fixture()
      event_uuid = Ecto.UUID.generate()
      question = List.first(quiz.quiz_questions)
      option = List.first(question.quiz_question_opts)

      # Simulate the bug: same opt appears twice with different response_count
      duplicate_opts = [option, %{option | response_count: option.response_count + 1}]

      assert {:ok, _updated_quiz} =
               Quizzes.submit_quiz(user, event_uuid, duplicate_opts, quiz.id)
    end

    test "repeat submissions cannot change answers or inflate distributions" do
      quiz = quiz_fixture(%{enabled: true})
      user = user_fixture()
      [question] = quiz.quiz_questions
      [first, second] = question.quiz_question_opts
      uuid = Ecto.UUID.generate()
      Phoenix.PubSub.subscribe(Claper.PubSub, "event:#{uuid}")

      for participant <- [Integer.to_string(user.id), user] do
        identity = if is_binary(participant), do: participant, else: participant.id
        assert {:ok, _} = Quizzes.submit_quiz(participant, uuid, [first], quiz.id)
        assert_receive {:quiz_updated, _}

        assert {:error, :already_submitted} =
                 Quizzes.submit_quiz(participant, uuid, [first], quiz.id)

        assert {:error, :already_submitted} =
                 Quizzes.submit_quiz(participant, uuid, [second], quiz.id)

        assert [%{quiz_question_opt_id: id}] = Quizzes.get_quiz_responses(identity, quiz.id)
        assert id == first.id
        refute_receive {:quiz_updated, _}
      end

      assert {:ok, updated} = Quizzes.submit_quiz("another", uuid, [second], quiz.id)
      [updated_question] = updated.quiz_questions
      assert [2, 1] == Enum.map(updated_question.quiz_question_opts, & &1.response_count)
      assert ["67", "33"] == Enum.map(updated_question.quiz_question_opts, & &1.percentage)
      assert Quizzes.get_submission_count(quiz.id) == 3
      assert Claper.Stats.get_distinct_quiz_responses([quiz.id]) == 3
    end

    test "one question response may include multiple options but cannot be extended later" do
      quiz =
        quiz_fixture(%{
          enabled: true,
          quiz_questions: [
            %{
              content: "Select both",
              type: "qcm",
              quiz_question_opts: [
                %{content: "First", is_correct: true},
                %{content: "Second", is_correct: true},
                %{content: "Third", is_correct: false}
              ]
            },
            %{
              content: "Next question",
              type: "qcm",
              quiz_question_opts: [%{content: "Next", is_correct: true}]
            }
          ]
        })

      [question, next_question] = quiz.quiz_questions
      [first, second, third] = question.quiz_question_opts
      uuid = Ecto.UUID.generate()

      assert {:ok, _} = Quizzes.submit_quiz("multi", uuid, [first, second, first], quiz.id)

      assert {:error, :already_submitted} =
               Quizzes.submit_quiz(
                 "multi",
                 uuid,
                 [third | next_question.quiz_question_opts],
                 quiz.id
               )

      assert length(Quizzes.get_quiz_responses("multi", quiz.id)) == 2

      assert {:ok, _} =
               Quizzes.submit_quiz("multi", uuid, next_question.quiz_question_opts, quiz.id)

      assert {2, 2} = Quizzes.calculate_user_score("multi", quiz.id)

      assert {:error, :already_submitted} =
               Quizzes.submit_quiz("multi", uuid, [third], quiz.id)

      assert length(Quizzes.get_quiz_responses("multi", quiz.id)) == 3

      assert {:ok, updated} = Quizzes.submit_quiz("other", uuid, [first], quiz.id)

      assert [2, 1, 0] ==
               Enum.map(hd(updated.quiz_questions).quiz_question_opts, & &1.response_count)
    end

    test "foreign options and closed quizzes do not persist responses" do
      quiz = quiz_fixture(%{enabled: true})
      other = quiz_fixture()
      [question] = other.quiz_questions
      uuid = Ecto.UUID.generate()

      assert {:error, :invalid_options} = Quizzes.submit_quiz("a", uuid, [], quiz.id)

      assert {:error, :invalid_options} =
               Quizzes.submit_quiz("a", uuid, question.quiz_question_opts, quiz.id)

      assert {:error, :not_open} =
               Quizzes.submit_quiz("a", uuid, question.quiz_question_opts, other.id)

      assert Quizzes.get_quiz_responses("a", quiz.id) == []
    end
  end
end
